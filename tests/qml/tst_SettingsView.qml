// SettingsView (qml/SettingsView.qml) defaults.
//
// SettingsView owns a `defaults` blob that _mergeDefaults() lays user-stored
// settings on top of, and _persistNow() writes the *whole* merged result back
// to AppController.appSettingsJson. So a default here is not inert: the first
// time the user changes any setting at all, every default in this blob becomes
// a stored value that Theme then reads. A default that disagrees with Theme's
// own fallback changes the app's behaviour as a side effect of an unrelated
// click, which is what these cases pin.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SettingsView"
    when: windowShown
    visible: true
    width: 900
    height: 600

    Item { id: host; anchors.fill: parent }

    function make() {
        const sv = createTemporaryQmlObject(
            'import TodoCpp; SettingsView { anchors.fill: parent }', host);
        verify(sv !== null);
        return sv;
    }

    function test_git_sync_scope_escape_stale_confirmation_and_new_destination() {
        const dialog = createTemporaryQmlObject('import TodoCpp; GitSyncReview {}', host);
        const saved = AppController.appSettingsJson;
        const remote = "git@internal:team/private.git";
        try {
            AppController.setGitSyncRemote(remote);
            AppController.runPersonalGitSync();
            tryCompare(dialog, "opened", true);
            verify(dialog.fact.includes(remote));
            const status = AppController.gitSyncStatus();
            verify(dialog.fact.includes(status.profileNames[0]));
            const cancel = findChild(dialog.contentItem, "sync-scope-cancel");
            const confirm = findChild(dialog.contentItem, "sync-scope-accept");
            tryVerify(() => cancel.activeFocus);
            keyClick(Qt.Key_Escape);
            tryCompare(dialog, "visible", false);
            verify(AppController.gitSyncStatus().needsReview);
            verify(!AppController.gitSyncStatus().syncing);

            AppController.setGitAutoSync(true);
            tryCompare(dialog, "opened", true);
            verify(dialog.automatic);
            AppController.setGitSyncFiles(true);
            tryCompare(dialog, "visible", false);
            verify(!confirm.enabled && !dialog.stillCurrent());
            verify(!AppController.gitSyncStatus().autoSync);
            AppController.setGitAutoSync(true);
            tryCompare(dialog, "opened", true);
            verify(dialog.fact.includes(I18n.t("settings.sync.scope.files")));
            confirm.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            tryCompare(dialog, "visible", false);
            verify(AppController.gitSyncStatus().autoSync);
            AppController.setGitSyncRemote("git@internal:team/another.git");
            verify(!AppController.gitSyncStatus().autoSync);
            verify(!AppController.gitSyncStatus().files);
            verify(AppController.gitSyncStatus().needsReview);
        } finally {
            dialog.close();
            AppController.setGitSyncRemote("");
            AppController.appSettingsJson = saved;
        }
    }

    function test_git_sync_actions_validate_the_visible_destination_before_using_it() {
        const saved = AppController.appSettingsJson;
        try {
            AppController.setGitSyncRemote("git@host:me/old.git");
            const sv = make();
            verify(sv.openSection("data"));
            tryVerify(() => !!findChild(sv, "settings-sync-remote-field"));
            const field = findChild(sv, "settings-sync-remote-field");
            const group = findChild(sv, "settings-data-sync-group");
            field.forceActiveFocus();
            field.text = "https://EXAMPLE_ONLY@host/repo.git";
            verify(!group.prepareDestination());
            verify(!field.text.includes("EXAMPLE_ONLY"));
            verify(!AppController.appSettingsJson.includes("EXAMPLE_ONLY"));
            compare(AppController.gitSyncStatus().remote, "git@host:me/old.git");
            field.text = "https://host/repo.git?token=EXAMPLE_ONLY";
            verify(!group.prepareDestination());
            verify(!field.text.includes("EXAMPLE_ONLY"));
            field.text = "https://host/new.git";
            verify(group.prepareDestination());
            compare(AppController.gitSyncStatus().remote, field.text);
            verify(AppController.gitSyncStatus().needsReview);
            verify(!AppController.gitSyncStatus().syncing);
        } finally {
            AppController.setGitSyncRemote("");
            AppController.appSettingsJson = saved;
        }
    }

    function test_smoke_load() {
        const sv = make();
        verify(sv.defaults !== undefined);
        verify(sv.defaults.calendar !== undefined);
    }

    // showWeekends defaulted to false here while Theme defaulted it to true.
    // Changing the accent colour was enough to persist the blob, and the
    // weekend columns then disappeared from the calendar — a setting the user
    // never touched, changed by a click somewhere else.
    function test_calendar_defaults_agree_with_theme() {
        const sv = make();
        const saved = AppController.appSettingsJson;

        AppController.appSettingsJson = "";   // Theme falls back to its own defaults
        const themeWeekStart    = Theme.weekStart;
        const themeTimeFormat   = Theme.timeFormat;
        const themeSnapMinutes  = Theme.snapMinutes;
        const themeShowWeekends = Theme.showWeekends;
        AppController.appSettingsJson = saved;

        compare(sv.defaults.calendar.showWeekends, themeShowWeekends);
        compare(sv.defaults.calendar.weekStart,    themeWeekStart);
        compare(sv.defaults.calendar.timeFormat,   themeTimeFormat);
        compare(sv.defaults.calendar.snapMinutes,  themeSnapMinutes);
    }

    // _mergeDefaults keeps an explicitly stored value, including a falsy one.
    function test_merge_defaults_keeps_a_stored_false() {
        const sv = make();
        const merged = sv._mergeDefaults({ calendar: { showWeekends: false } });
        compare(merged.calendar.showWeekends, false);
        // unrelated keys still come from the defaults
        compare(merged.calendar.weekStart, sv.defaults.calendar.weekStart);
    }

    function test_auto_scheduling_is_opt_in_and_the_manual_duration_stays_available() {
        const sv = make();
        const saved = AppController.appSettingsJson;
        const defaults = sv._mergeDefaults({ calendar: { focusBlockDuration: 75 } });
        compare(defaults.calendar.autoFocusBlock, false);
        sv.settings = defaults;
        const row = { section: "calendar", key: "settings.cal.focusDuration" };
        verify(sv.revealItem(row));
        const automatic = findChild(sv, "settings-cal-auto-focus");
        const duration = findChild(sv, "settings-cal-focus-duration");
        tryVerify(() => automatic.visible && duration.visible);
        compare(automatic.checked, false);
        compare(duration.value, 75);
        for (const enabled of [true, false]) {
            sv.settings = sv._mergeDefaults({ calendar: { autoFocusBlock: enabled, focusBlockDuration: 45 } });
            compare(automatic.checked, enabled);
            verify(duration.visible);
            compare(duration.value, 45);
        }
        compare(AppController.appSettingsJson, saved);
    }

    // ─── Integrations: connecting by hand ─────────────────────────────
    // The Connect button was hidden on any card that could do a browser
    // sign-in, so an OAuth-capable provider filled in under Advanced — a
    // personal access token, a self-hosted Jira — showed a full set of fields
    // and nothing but "Test connection" to press.

    // Settings are app-wide, so every case that writes them puts back what it
    // found — including one that fails partway through.
    property string savedSettings: ""
    property bool settingsSaved: false

    function cleanup() {
        if (!settingsSaved)
            return;
        AppController.appSettingsJson = savedSettings;
        settingsSaved = false;
    }

    // One provider's card, picked in the tracker list, with `cfg` as its
    // stored config.
    function _card(sv, provider, cfg) {
        if (!settingsSaved) {
            savedSettings = AppController.appSettingsJson;
            settingsSaved = true;
        }
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.integrations = settings.integrations || ({});
        settings.integrations[provider] = cfg;
        AppController.appSettingsJson = JSON.stringify(settings);
        sv._loadFromController();
        sv.activeSection = "integrations";
        sv.pickedTracker = provider;
        tryVerify(function () { return findChild(sv, "int-card-" + provider) !== null; },
                  2000, provider + " must have a card on the Integrations page");
        const card = findChild(sv, "int-card-" + provider);
        // Only the picked tracker's detail shows (DG-093); a hidden one makes
        // every child read `visible: false`.
        tryVerify(function () { return card.visible; }, 1000, provider + " detail did not show");
        return card;
    }

    function test_mattermost_switches_method_without_saving_or_losing_login() {
        const card = _card(make(), "mattermost", ({}));
        const mode = findChild(card, "int-login-method-mattermost");
        const login = findChild(card, "int-login-mattermost-loginId-field");
        const password = findChild(card, "int-login-mattermost-password-field");
        const code = findChild(card, "int-login-mattermost-mfaToken-field");
        const token = findChild(card, "int-field-mattermost-token-field");
        verify(mode && mode.visible && login && password && code && token);
        mode.picked("password");
        tryVerify(() => login.visible && !token.visible);
        login.text = "synthetic";
        const before = AppController.appSettingsJson;
        password.forceActiveFocus();
        compare(password.echoMode, TextInput.Password);
        compare(code.echoMode, TextInput.Password);
        mode.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Right);
        tryVerify(() => token.visible && !login.visible && !password.visible);
        compare(token.echoMode, TextInput.Password);
        keyClick(Qt.Key_Left);
        tryVerify(() => login.visible && !token.visible);
        compare(login.text, "synthetic");
        compare(AppController.appSettingsJson, before);
    }

    function test_mattermost_retry_keeps_only_the_login_and_success_clears_the_form() {
        const card = _card(make(), "mattermost", ({}));
        const login = findChild(card, "int-login-mattermost-loginId-field");
        const password = findChild(card, "int-login-mattermost-password-field");
        const code = findChild(card, "int-login-mattermost-mfaToken-field");
        verify(login && password && code);
        login.text = "test-user";
        password.text = "synthetic-password";
        code.text = "102030";
        AppController.integrationLoginFinished("jira", false);
        compare(password.text, "synthetic-password");
        AppController.integrationLoginFinished("mattermost", false);
        compare(login.text, "test-user");
        compare(password.text, "");
        compare(code.text, "");
        password.text = "retry";
        code.text = "405060";
        AppController.integrationLoginFinished("mattermost", true);
        compare(login.text, "");
        compare(password.text, "");
        compare(code.text, "");
    }

    function test_mattermost_login_draft_never_crosses_accounts() {
        const sv = make();
        const card = _card(sv, "mattermost", ({}));
        const inputs = ["loginId", "password", "mfaToken"].map(key =>
            findChild(card, "int-login-mattermost-" + key + "-field"));
        for (const field of inputs) field.text = "synthetic";
        const integrations = Object.assign({}, sv.settings.integrations, {
            mattermost: Object.assign({}, card.conf, {connectionId: "other"})
        });
        sv.settings = Object.assign({}, sv.settings, {integrations});
        for (const field of inputs) compare(field.text, "");
    }

    function test_sign_out_confirmation_expires_when_the_server_changes() {
        const sv = make();
        const card = _card(sv, "jira", { connected: true, enabled: false, baseUrl: "https://first.invalid",
            profileId: AppController.activeProfileId });
        const dialog = findChild(card, "int-access-jira");
        const link = findChild(card, "int-disconnect-jira");
        verify(dialog && link && link.visible);
        const before = AppController.appSettingsJson;
        link.activated();
        tryCompare(dialog, "opened", true);
        verify(dialog.eyebrow.includes("first.invalid"));
        const integrations = Object.assign({}, sv.settings.integrations, {
            jira: Object.assign({}, card.conf, {baseUrl: "https://second.invalid"})
        });
        sv.settings = Object.assign({}, sv.settings, {integrations});
        tryCompare(dialog, "visible", false);
        compare(AppController.appSettingsJson, before);
    }

    function test_new_account_gets_empty_fields_and_removal_restores_read_only() {
        const sv = make();
        const card = _card(sv, "jira", {connected:true, enabled:false, baseUrl:"https://jira.invalid",
            profileId: AppController.activeProfileId, writeComments:true});
        const original = AppController.integrationSecret("jira", "token");
        AppController.setIntegrationSecret("jira", "token", "synthetic-pat");
        try {
            const add = findChild(card, "int-account-add-jira");
            const picker = findChild(card, "int-account-menu-jira-value");
            const dialog = findChild(card, "int-account-dialog-jira");
            const apply = findChild(dialog, "int-account-apply-jira");
            verify(add.visible);
            verify(!picker.visible);
            add.activated();
            tryCompare(dialog, "visible", true);
            verify(!apply.enabled);
            findChild(dialog, "int-account-name-jira").text = "Consulting";
            tryCompare(apply, "enabled", true);
            apply.clicked();
            tryCompare(dialog, "visible", false);
            tryCompare(picker, "visible", true);
            compare(card.conf.connectionName, "Consulting");
            compare(card.conf.connected, false);
            verify(!card.conf.writeComments);
            compare(AppController.integrationSecret("jira", "token"), "");
            verify(AppController.appSettingsJson.indexOf("synthetic-pat") < 0);
            picker.picked("primary");
            tryCompare(dialog, "visible", true);
            dialog.close();
            tryCompare(dialog, "visible", false);
            compare(card.conf.connectionName, "Consulting");
            picker.picked("remove");
            tryCompare(dialog, "visible", true);
            apply.clicked();
            tryCompare(picker, "visible", false);
            compare(card.conf.baseUrl, "https://jira.invalid");
            verify(!card.conf.enabled);
            verify(!card.conf.writeComments);
            compare(AppController.integrationSecret("jira", "token"), "synthetic-pat");
        } finally {
            const remove = AppController.trackerConnectionChange("jira", "remove", "");
            if (remove.key) AppController.changeTrackerConnection("jira", "remove", "", remove.key);
            AppController.setIntegrationSecret("jira", "token", original);
        }
    }

    function test_changing_a_sync_profile_requires_a_separate_confirmation() {
        const sv = make();
        const card = _card(sv, "jira", { connected: true, profileId: "deleted-profile", writeComments: true });
        const choice = findChild(card, "int-profile-choice-jira-value");
        verify(choice !== null);
        compare(choice.value, "deleted-profile");
        compare(choice.text, I18n.t("trackerProfile.missing"));
        const dialog = findChild(card, "int-profile-change-jira");
        verify(dialog !== null);
        choice.picked(AppController.activeProfileId);
        tryCompare(dialog, "visible", true);
        compare(card.conf.profileId, "deleted-profile");
        dialog.close();
        tryCompare(dialog, "visible", false);
        compare(card.conf.profileId, "deleted-profile");
        choice.picked(AppController.activeProfileId);
        tryCompare(dialog, "visible", true);
        findChild(dialog, "int-profile-apply-jira").clicked();
        tryCompare(choice, "value", AppController.activeProfileId);
        verify(!card.conf.writeComments);
    }

    function test_connect_is_offered_for_a_hand_filled_oauth_card() {
        const sv = make();

        // A client ID is what makes a card one-click-capable without a baked
        // credential — the self-hosted path, and the shape every OAuth card
        // has in a release build.
        const card = _card(sv, "jira", { clientId: "cid" });
        compare(card.canOneClick, true);

        const connect = findChild(sv, "int-connect-jira");
        verify(connect !== null);
        compare(connect.visible, false, "the browser button is the default for a one-click card");

        card.advanced = true;
        compare(connect.visible, true, "fields on screen with no way to connect is a dead end");
    }

    // Redmine has no browser flow in any build, so its card is the token-only
    // shape — the one the Connect button never left.
    function test_connect_stays_on_a_card_that_cannot_use_the_browser() {
        const sv = make();

        const card = _card(sv, "redmine", ({}));
        compare(card.canOneClick, false);
        compare(findChild(sv, "int-connect-redmine").visible, true);
    }

    function test_a_connected_card_has_nothing_left_to_connect() {
        const sv = make();

        const card = _card(sv, "jira", { clientId: "cid", connected: true });
        card.advanced = true;
        compare(findChild(sv, "int-connect-jira").visible, false);
    }

    // A stored 0 is a real value. These reads used `|| <default>`, so a
    // A stored 0 is a real value. These reads used `|| <default>`, so a
    // hand-edited zero silently became the default instead.
    function test_merge_defaults_keeps_a_stored_zero() {
        const sv = make();
        const merged = sv._mergeDefaults({
            calendar: { snapMinutes: 0, focusBlockDuration: 0 },
            notifications: { deadlineLeadHours: 0 }
        });
        compare(merged.calendar.snapMinutes, 0);
        compare(merged.calendar.focusBlockDuration, 0);
        compare(merged.notifications.deadlineLeadHours, 0);
    }

    // A mapped status must show its column, not "Auto" (audit B1): the combo
    // read indexOfValue() before it had a model and never looked again.
    function test_status_map_combo_shows_the_chosen_column() {
        const sv = make();
        const card = _card(sv, "jira", {
            clientId: "cid", connected: true,
            seenStatuses: ["In Progress"],
            statusMap: { "In Progress": "blocked" }
        });
        tryVerify(function () { return findChild(sv, "status-map-combo") !== null; }, 2000);
        const combo = findChild(sv, "status-map-combo");
        tryCompare(combo, "value", "blocked");
        verify(combo.currentIndex >= 0);
        compare(combo.options[combo.currentIndex].value, "blocked");
    }

    function test_long_stored_query_is_not_a_pending_truncated_edit_on_blur() {
        const row = createTemporaryQmlObject('import TodoCpp; SettingsTextRow { objectName:"long-filter"; width:620; label:"JQL"; property int saves:0; onCommitted: ++saves }', host);
        const query = "project = PAY AND key in (" + "PAY-701,".repeat(4200) + "PAY-924)";
        row.value = query;
        const field = findChild(row, "long-filter-field");
        compare(field.text.length, query.length);
        field.forceActiveFocus(Qt.TabFocusReason);
        verify(field.activeFocus);
        host.forceActiveFocus(Qt.TabFocusReason);
        compare(row.saves, 0);
        compare(row.pendingText(), null);
        verify(field.text.endsWith("PAY-924)"));
    }

    function test_custom_status_wraps_and_can_go_back_to_automatic_without_losing_focus() {
        const status = "CAB/" + "ВнутреннийКонтур".repeat(7) + " <финальный этап>";
        const card = _card(make(), "jira", {
            connected: true, clientId:"cid", seenStatuses: [status]
        });
        const block = findChild(card, "status-map-jira");
        block.userOpen = true;
        const row = findChild(card, "status-map-row");
        const label = findChild(row, "status-map-label");
        const hint = findChild(row, "status-map-hint");
        const pick = () => findChild(card, "status-map-combo");
        tryVerify(() => label.visible && label.lineCount > 1 && hint.visible);
        compare(label.text, status);
        verify(!label.truncated && !hint.truncated);
        tryVerify(() => hint.mapToItem(row, 0, hint.height).y <= row.height + 1);
        verify(label.mapToItem(row, label.width, 0).x < pick().mapToItem(row, 0, 0).x);
        pick().forceActiveFocus(Qt.TabFocusReason);
        const review = pick().options.findIndex(o => o.value === "review");
        verify(review >= 0);
        pick().activated(review);
        tryVerify(() => pick() && pick().value === "review" && pick().activeFocus);
        const reset = pick().options.findIndex(o => o.value === "");
        verify(reset >= 0);
        pick().activated(reset);
        tryVerify(() => pick() && pick().value === "todo" && pick().activeFocus);
        verify(!pick().options.some(o => o.value === ""));
        compare(AppController.statusMappingFor("jira")[0].overridden, false);
    }

    // The mapping is open, as the sheet shows it (DG-093), and a status the
    // built-in table does not know says the default was picked.
    function test_status_map_is_open_and_flags_unknown_statuses() {
        const sv = make();
        const card = _card(sv, "jira", {
            clientId: "cid", connected: true,
            seenStatuses: ["In Progress", "Needs triage", "Done"]
        });
        tryVerify(function () { return findChild(card, "status-map-combo") !== null; }, 2000);
        const block = findChild(card, "status-map-jira");
        verify(block.visible, "the mapping is hidden");
        const rows = AppController.statusMappingFor("jira");
        const triage = rows.filter((r) => r.status === "Needs triage")[0];
        compare(triage.known, false);
        compare(rows.filter((r) => r.status === "Done")[0].known, true);
    }

    // Dogfood 2026-10-20: the statuses of the synced projects, a heading per
    // project when there are several, none "not recognised" when Jira said
    // what kind each one is.
    function test_status_map_groups_project_statuses() {
        const sv = make();
        const card = _card(sv, "jira", {
            clientId: "cid", connected: true,
            projectStatuses: {
                "HT": [ { name: "Selected for Development", category: "new" },
                        { name: "Ready for Testing", category: "indeterminate" } ],
                "OPS": [ { name: "Awaiting CAB", category: "indeterminate" } ]
            }
        });
        tryVerify(function () { return findChild(card, "status-map-combo") !== null; }, 2000);
        const rows = AppController.statusMappingFor("jira");
        compare(rows.length, 3);
        for (let i = 0; i < rows.length; i++)
            verify(rows[i].known, rows[i].status + " reads as not recognised");
        compare(rows.filter((r) => r.status === "Awaiting CAB")[0].column, "prog");
        // Folded while nothing needs a decision; opened to look.
        findChild(card, "status-map-jira").userOpen = true;
        const heads = [];
        const walk = (item) => {
            for (let i = 0; i < item.children.length; i++) {
                const c = item.children[i];
                if (c.objectName === "status-map-group" && c.visible) heads.push(c.text);
                walk(c);
            }
        };
        walk(card);
        verify(heads.indexOf("HT") >= 0 && heads.indexOf("OPS") >= 0, "group headings: " + heads.join(","));
    }

    // ─── Integrations: busy buttons and the last error (DES-5) ─────────
    // "Sync now" and "Test connection" stayed clickable while the request ran,
    // and a failure lived only in a toast that was gone in three seconds.

    SignalSpy { id: activatedSpy; signalName: "activated" }

    function test_a_running_sync_is_busy_and_ignores_a_second_press() {
        const sv = make();
        IntegrationActivity.clear("redmine");
        _card(sv, "redmine", { connected: true });
        const sync = findChild(sv, "int-sync-redmine");
        verify(sync !== null);
        compare(sync.available, true);

        IntegrationActivity.start("redmine", "sync");
        compare(sync.busy, true);
        compare(sync.available, false, "a busy button still took presses");
        compare(sync.shownText, I18n.t("settings.integrations.syncing"));
        compare(sync.Accessible.name, I18n.t("settings.integrations.syncing"));

        activatedSpy.clear();
        activatedSpy.target = sync;
        sync.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(activatedSpy.count, 0, "Return ran a sync that is already running");
        verify(sync.activeFocus, "going busy took the keyboard away");

        IntegrationActivity.finish("redmine", "sync", true, "");
        compare(sync.busy, false);
        compare(sync.available, true);
    }

    function test_a_failure_stays_on_the_card_until_the_next_success() {
        const sv = make();
        IntegrationActivity.clear("redmine");
        _card(sv, "redmine", { connected: true });
        const err = findChild(sv, "int-last-error-redmine");
        const synced = findChild(sv, "int-last-sync-redmine");
        compare(err.visible, false);

        IntegrationActivity.start("redmine", "test");
        IntegrationActivity.finish("redmine", "test", false, "Redmine: 401 bad token");
        compare(err.visible, true, "the error went with the toast");
        verify(err.text.indexOf("401 bad token") >= 0, err.text);
        compare(findChild(sv, "int-test-redmine").busy, false);

        IntegrationActivity.finish("redmine", "sync", true, "");
        compare(err.visible, false, "a sync that worked left the old error up");
        compare(synced.visible, true, "no last-sync time after a sync");
    }

    // The real round trip: a card marked connected with no token has no
    // tracker behind it, so AppController answers the sync at once — as a
    // failure the card keeps, not only a toast.
    function test_sync_now_with_no_tracker_shows_why() {
        const sv = make();
        IntegrationActivity.clear("redmine");
        _card(sv, "redmine", { connected: true });
        const sync = findChild(sv, "int-sync-redmine");
        sync.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(sync.busy, false, "the answer came back and the button stayed busy");
        const err = findChild(sv, "int-last-error-redmine");
        compare(err.visible, true);
        verify(err.text.length > 0);
    }

    // Settings is rebuilt as the user moves around; an answer that came in
    // meanwhile is still on the card when they come back.
    function test_the_last_error_outlives_the_settings_view() {
        IntegrationActivity.clear("redmine");
        IntegrationActivity.finish("redmine", "sync", false, "Redmine sync failed: 404");
        const sv = make();
        _card(sv, "redmine", { connected: true });
        const err = findChild(sv, "int-last-error-redmine");
        compare(err.visible, true);
        verify(err.text.indexOf("404") >= 0, err.text);
        IntegrationActivity.clear("redmine");
        compare(err.visible, false);
    }

    function test_a_busy_limit_frees_a_button_nobody_answered() {
        const sv = make();
        IntegrationActivity.clear("redmine");
        _card(sv, "redmine", { connected: true });
        IntegrationActivity.start("redmine", "sync");
        IntegrationActivity.expire(Date.now() + 10 * 60 * 1000);
        compare(findChild(sv, "int-sync-redmine").busy, false);
        compare(findChild(sv, "int-last-error-redmine").visible, false,
                "a timeout is not an answer and must not invent an error");
    }

    function test_integration_activity_is_bound_to_the_connection_and_action() {
        const id = "redmine";
        const saved = AppController.appSettingsJson;
        IntegrationActivity.clear(id);
        try {
            const cfg = JSON.parse(saved || "{}");
            cfg.integrations = cfg.integrations || {};
            cfg.integrations[id] = {connectionId:"A",connected:false};
            AppController.appSettingsJson = JSON.stringify(cfg);
            IntegrationActivity.start(id, "sync");
            IntegrationActivity.finish(id, "sync", false, "Lost access");
            IntegrationActivity.finish(id, "test", true, "");
            compare(IntegrationActivity.states[id].error, "Lost access");
            IntegrationActivity.start(id, "test");
            cfg.integrations[id].connectionId = "B";
            AppController.appSettingsJson = JSON.stringify(cfg);
            tryVerify(() => !IntegrationActivity.states[id]);
            AppController.integrationActionFinished(id, "test", false, "Old answer");
            verify(!IntegrationActivity.states[id]);
        } finally {
            IntegrationActivity.clear(id);
            AppController.appSettingsJson = saved;
        }
    }

    // ─── Settings actions on the keyboard (DES-8) ──────────────────────
    // Export, Import, Restore, Wipe, Report, Logs, Check updates were
    // Rectangle + MouseArea: no Tab stop, no name, no disabled state.

    // SHELL-9 (audit 2026-09-30): the standup time took "25:00", "abc" and
    // an empty field as they were, and the reminder then stopped. Invalid
    // input is put back; "9:30" is stored as "09:30".
    function test_standup_time_is_validated_and_normalised() {
        const sv = make();
        sv.activeSection = "calendar";
        tryVerify(function () { return findChild(sv, "standupTimeRow-field") !== null; }, 2000);
        const row = findChild(sv, "standupTimeRow");
        const field = findChild(sv, "standupTimeRow-field");
        sv.set("calendar", "standupTime", "10:00");

        const bad = ["25:00", "abc", "", "9:3"];
        for (let i = 0; i < bad.length; i++) {
            field.text = bad[i];
            row.commitPending();
            compare(sv.settings.calendar.standupTime, "10:00", "stored '" + bad[i] + "'");
        }
        field.text = "25:00";
        verify(row.invalid);
        verify(row.status.length > 0, "no message for an invalid time");

        field.text = "9:30";
        row.commitPending();
        compare(sv.settings.calendar.standupTime, "09:30");
        sv.set("calendar", "standupTime", "10:00");
    }

    function test_data_actions_are_on_the_tab_path_and_named() {
        const sv = make();
        sv.activeSection = "data";
        // Резервные копии: two buttons; Экспорт: one, named for its row.
        tryVerify(function () { return findChild(sv, "settings-export-export-click") !== null; }, 2000);
        const exp = findChild(sv, "settings-backups-restore-click");
        const imp = findChild(sv, "settings-export-export-click");
        verify(exp.activeFocusOnTab);
        compare(exp.Accessible.role, Accessible.Button);
        compare(exp.Accessible.name, I18n.t("settings.data.restoreDots"));
        compare(imp.Accessible.name, I18n.t("settings.data.export") + ": " + I18n.t("settings.data.exportDots"));
        // The backup rows come first (Резервные копии), then Import and
        // export in a card of its own: Tab walks on to it.
        exp.forceActiveFocus();
        for (let i = 0; i < 12 && !imp.activeFocus; i++) keyClick(Qt.Key_Tab);
        verify(imp.activeFocus, "Tab from Backups did not reach Export");
    }

    function test_backup_default_matches_controller_and_escape_cancels_only_restore() {
        const sv = make();
        sv.settings = {};
        sv.openSection("data");
        let data = null;
        tryVerify(() => !!(data = findChild(sv, "settings-data-root")) && data.visible);
        const auto = findChild(sv, "settings-data-auto-backup");
        const interval = findChild(sv, "settings-data-backup-interval");
        verify(auto.checked && interval.visible);
        sv.settings = { data: { autoBackup: false } };
        tryVerify(() => !auto.checked && !interval.visible);
        data.backups = [{ fileName: "synthetic-copy.json", sizeKb: 384, mtime: new Date().toISOString() }];
        let show = null;
        tryVerify(() => !!(show = findChild(sv, "settings-backups-list-click")));
        show.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => data.backupsOpen);
        const restore = findChild(sv, "settings-restore-backup");
        restore.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Space);
        tryVerify(() => restore.armed);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !restore.armed);
        compare(sv.activeSection, "data");
        verify(data.backupsOpen);
    }

    // Design audit DES-16: "Delete everything" asks in a dialog that names
    // the profiles that go, with focus on Cancel; nothing is wiped until the
    // red button in it is pressed.
    function test_wipe_asks_in_a_dialog_with_focus_on_cancel() {
        const sv = make();
        sv.activeSection = "data";
        tryVerify(function () { return findChild(sv, "settings-wipe") !== null; }, 2000);
        const wipe = findChild(sv, "settings-wipe");
        // Under the section's "more" line (DG-090).
        findChild(findChild(sv, "settings-block-data"), "settings-more-toggle").parent.userOpen = true;
        const dialog = findChild(sv, "settings-wipe-dialog");
        verify(dialog !== null);
        const before = AppController.profiles.length;
        wipe.forceActiveFocus();
        keyClick(Qt.Key_Space);
        tryVerify(function () { return dialog.opened; }, 1000, "Space did not open the wipe dialog");
        const body = findChild(dialog.contentItem, "small-dialog-fact");
        const firstName = AppController.profiles[0].name;
        verify(body.text.indexOf(firstName) >= 0, "the dialog does not name the profiles: " + body.text);
        const cancel = findChild(dialog.contentItem, "settings-wipe-cancel");
        const confirm = findChild(dialog.contentItem, "settings-wipe-commit");
        const review = dialog.ticket;
        verify(review.length > 0);
        verify(!confirm.enabled, "test hosts do not own a desktop reset handler");
        const status = findChild(dialog.contentItem, "small-dialog-eyebrow");
        tryVerify(() => !!dialog.problem && status.visible && status.text === dialog.problem);
        verify(status.mapToItem(dialog.contentItem, 0, 0).y < body.mapToItem(dialog.contentItem, 0, 0).y);
        tryVerify(function () { return cancel.activeFocus; }, 1000, "focus is not on Cancel");
        keyClick(Qt.Key_Escape);
        tryVerify(function () { return !dialog.opened; }, 1000);
        compare(dialog.ticket, "");
        verify(!AppController.resetToFirstRun(review), "Escape invalidates the review even if a late result arrives");
        compare(AppController.profiles.length, before, "the profiles were touched");
    }

    function test_help_and_about_actions_are_named_buttons() {
        const sv = make();
        savedSettings = AppController.appSettingsJson;
        settingsSaved = true;
        const names = {
            "settings-report-issue-open-click": I18n.t("settings.help.report") + ": " + I18n.t("settings.help.open"),
            "settings-open-logs-diagnostics-click": sv.opt(I18n.t("settings.about.diagnostics")),
            "settings-open-logs-open-click": sv.opt(I18n.t("settings.about.openLogs")),
            "settings-licenses-open-click": I18n.t("settings.about.licenses") + ": " + sv.opt(I18n.t("settings.help.open")),
            "settings-check-updates-click": I18n.t("settings.about.checkUpdates")
        };
        for (const id in names) {
            sv.openSection(id === "settings-report-issue-open-click" ? "help" : "about");
            if (id === "settings-licenses-open-click") {
                const about = findChild(sv, "settings-block-about");
                const more = findChild(about, "settings-more-click");
                verify(more && more.visible && more.activeFocusOnTab);
                if (!more.checked) {
                    more.forceActiveFocus(Qt.TabFocusReason);
                    keyClick(Qt.Key_Return);
                    tryCompare(more, "checked", true);
                }
            }
            const b = findChild(sv, id);
            verify(b !== null, id);
            verify(b.visible, id);
            verify(b.activeFocusOnTab, id + " is not on the Tab path");
            compare(b.Accessible.role, Accessible.Button, id);
            compare(b.Accessible.name, names[id], id);
            if (id === "settings-open-logs-diagnostics-click") {
                let opened = 0;
                sv.diagnosticsRequested.connect(() => ++opened);
                b.forceActiveFocus(Qt.TabFocusReason);
                keyClick(Qt.Key_Return);
                compare(opened, 1);
            }
        }
    }

    // The button itself: Return, Enter and Space run it, a disabled one
    // neither runs nor looks live. (The Settings instances open a browser,
    // a folder or the network, so their keys are pinned here instead.)
    function test_action_button_keys_and_disabled_state() {
        const b = createTemporaryQmlObject('import TodoCpp; ActionButton { text: "Go" }', host);
        activatedSpy.clear();
        activatedSpy.target = b;
        b.forceActiveFocus();
        verify(b.activeFocus);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Enter);
        keyClick(Qt.Key_Space);
        compare(activatedSpy.count, 3);
        compare(b.opacity, 1);

        b.enabled = false;
        compare(b.available, false);
        compare(b.opacity, 0.45, "a disabled button looked live");
        b.press();
        compare(activatedSpy.count, 3, "a disabled button still ran");
    }

    // SHELL-11: the section list is one Tab stop. Tab from it goes into the
    // open section's body instead of opening the next section; Down still
    // moves through the list and opens what it lands on.
    function test_tab_from_the_nav_enters_the_section_body() {
        const sv = make();
        sv.activeSection = "appearance";
        const profileRow = findChild(sv, "settings-nav-appearance");
        const appearanceRow = findChild(sv, "settings-nav-tasks");
        verify(profileRow !== null && appearanceRow !== null);
        verify(profileRow.activeFocusOnTab);
        verify(!appearanceRow.activeFocusOnTab, "every nav row is a Tab stop");
        profileRow.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Tab);
        compare(sv.activeSection, "appearance", "Tab opened another section");
        const f = profileRow.Window.window.activeFocusItem;
        verify(f !== null);
        verify(String(f.objectName).indexOf("settings-nav-") !== 0, "Tab stayed in the nav: " + f.objectName);

        profileRow.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Down);
        verify(appearanceRow.activeFocus);
        compare(sv.activeSection, "tasks");
        verify(appearanceRow.activeFocusOnTab);
        verify(!profileRow.activeFocusOnTab);

        // A search that hides the open section leaves its first hit the stop.
        const target = sv.sections[sv.sections.length - 1];
        sv.searchText = target.title;
        verify(sv._navTabIndex >= 0, "no nav row is a Tab stop under a search");
        verify(sv._sectionMatches(sv.sections[sv._navTabIndex]));
        verify(sv.sections[sv._navTabIndex].id !== "tasks");
        sv.searchText = "";
    }

    // ─── Search finds single settings (APP-207) ───────────────────────

    // The page item showing `text` as a row label.
    function _row(sv, text) {
        const walk = (it) => {
            const kids = it ? it.children : [];
            for (let i = 0; i < kids.length; i++) {
                const k = kids[i];
                if (k && k.hasLabel !== undefined && k.stackBelow !== undefined && k.label === text) return k;
                const sub = walk(k);
                if (sub) return sub;
            }
            return null;
        };
        return walk(sv);
    }
    function _inside(item, ancestor) {
        for (let p = item; p; p = p.parent)
            if (p === ancestor) return true;
        return false;
    }

    // A setting's own title finds its section in every section that has
    // settings, and the nav row says how many it found.
    function test_search_finds_a_setting_of_every_section() {
        const sv = make();
        sv._indexWanted = true;   // built on the first keystroke otherwise
        const seen = {};
        for (let i = 0; i < sv.searchIndex.length; i++) {
            const e = sv.searchIndex[i];
            if (e.kind !== "row" || seen[e.section] || !sv.openSection(e.section)) continue;
            // Controls mirrored in General have a single result there.
            if (sv.searchIndex.findIndex(r => r.key === e.key) < i) continue;
            seen[e.section] = true;
            sv.searchText = e.title;
            const sec = sv.sections.filter((s) => s.id === e.section)[0];
            verify(sv._sectionMatches(sec), e.title + " does not find " + e.section);
            verify((sv.searchCounts[e.section] || 0) >= 1, "no count for " + e.section);
            const navRow = findChild(sv, "settings-nav-" + e.section);
            verify(navRow.visible, e.section + " hidden while its setting matches");
            const badge = findChild(sv, "settings-nav-count-" + e.section);
            verify(badge.visible && Number(badge.text) >= 1, "no count shown for " + e.section);
        }
        sv.searchText = "";
        verify(Object.keys(seen).length >= 10, "too few sections with rows: " + Object.keys(seen));
    }

    // A section with no matching setting and a title that does not match
    // leaves the nav.
    function test_search_hides_sections_without_a_hit() {
        const sv = make();
        sv.searchText = I18n.t("settings.sound.meetingMinutes");
        verify(findChild(sv, "settings-nav-notifications").visible);
        verify(!findChild(sv, "settings-nav-git").visible, "Git kept with nothing matching");
        sv.searchText = "";
    }

    // Enter: the section opens, the page scrolls to the first matching
    // setting and focus lands on it.
    function test_enter_opens_the_section_on_the_setting() {
        const sv = make();
        sv.activeSection = "about";
        const text = I18n.t("settings.safety.beforeImport");   // mid-page, Подстраховка
        sv.searchText = text;
        const field = findChild(sv, "settings-search");
        field.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(sv.activeSection, "safety");
        tryVerify(() => _row(sv, text) !== null, 2000, "row not built");
        const row = _row(sv, text);
        // Focus lands once the scroll has settled on the laid-out page.
        tryVerify(() => _inside(sv.Window.activeFocusItem, row), 4000, "focus is not on the setting");
        // In view: the row sits inside the body's visible band.
        tryVerify(() => {
            let fl = row.parent;
            while (fl && fl.contentY === undefined) fl = fl.parent;
            const y = row.mapToItem(fl, 0, 0).y;
            return y >= 0 && y + row.height <= fl.height;
        }, 3000, "the setting was not scrolled into view");
        compare(row.searchMark, 1, "the matching row is not marked");
        sv.searchText = "";
    }

    // Matching rows of the open section are marked, the rest step back;
    // clearing the search puts them all back.
    function test_open_section_marks_hits_and_dims_the_rest() {
        const sv = make();
        sv.activeSection = "appearance";
        const appBlock = findChild(sv, "settings-block-appearance");
        const hitText = I18n.t("settings.appearance.reducedMotion");
        const other = I18n.t("settings.appearance.density");
        tryVerify(() => _row(appBlock, hitText) !== null && _row(appBlock, other) !== null);
        sv.searchText = hitText;
        tryCompare(_row(appBlock, hitText), "searchMark", 1);
        tryCompare(_row(appBlock, other), "searchMark", -1);
        tryVerify(() => _row(appBlock, other).opacity < 1, 1000);
        sv.searchText = "";
        tryCompare(_row(appBlock, other), "searchMark", 0);
        tryCompare(_row(appBlock, other), "opacity", 1);
    }

    // People search in English in a Russian UI: an English title still finds
    // the setting.
    function test_english_query_finds_in_russian() {
        const savedLang = AppController.language;
        AppController.language = "ru";
        const sv = make();
        sv.searchText = "Animations";
        const found = sv.searchMatches.map((m) => m.key);
        const appearanceHit = sv._sectionMatches(sv.sections.filter((s) => s.id === "appearance")[0]);
        const ruTitle = I18n.t("settings.appearance.reducedMotion");
        sv.searchText = "";
        AppController.language = savedLang;
        verify(found.indexOf("settings.appearance.reducedMotion") >= 0, "English query found nothing in ru: " + found);
        verify(appearanceHit);
        verify(ruTitle !== "Animations", "the UI was not in Russian");
    }

    // Nothing matches: the empty state says so; Esc restores every section.
    function test_nothing_found_then_escape_clears() {
        const sv = make();
        const field = findChild(sv, "settings-search");
        field.forceActiveFocus();
        sv.searchText = "zzqxv-no-such-setting";
        verify(sv.searchEmpty);
        const empty = findChild(sv, "settings-search-empty");
        verify(empty !== null && empty.visible, "no empty state");
        keyClick(Qt.Key_Escape);
        compare(sv.searchText, "");
        compare(field.text, "");
        verify(!empty.visible);
        for (let i = 0; i < sv.sections.length; i++)
            verify(findChild(sv, "settings-nav-" + sv.sections[i].id).visible, sv.sections[i].id + " still hidden");
    }

    // Down from the search walks the filtered nav, skipping hidden rows.
    function test_arrows_walk_the_filtered_nav() {
        const sv = make();
        sv.activeSection = "profile";
        sv.searchText = I18n.t("settings.sound.meetingMinutes");
        const field = findChild(sv, "settings-search");
        field.forceActiveFocus();
        keyClick(Qt.Key_Down);
        const f = sv.Window.activeFocusItem;
        verify(f && f.visible && String(f.objectName).indexOf("settings-nav-") === 0, "Down did not reach a visible nav row");
        verify(sv._navTabIndex >= 0 && sv._sectionMatches(sv.sections[sv._navTabIndex]));
        sv.searchText = "";
    }

    // Integration fields come from the provider catalogue: "JQL" finds Jira.
    function test_provider_fields_are_searchable() {
        const sv = make();
        sv.searchText = "JQL";
        const hit = sv.searchMatches.filter((m) => m.section === "integrations");
        sv.searchText = "";
        verify(hit.length >= 1, "JQL found nothing");
        compare(hit[0].objectName, "int-card-jira");
    }

    function test_provider_deep_link_builds_one_form_and_preserves_input_between_visits() {
        const sv = make();
        sv.pickedTracker = "github";
        sv.searchText = "SSO GitLab";
        verify(!sv._blockFor("integrations").loaded);
        verify(sv._openFirstMatch());
        tryCompare(sv, "pickedTracker", "gitlab");
        verify(!findChild(sv, "int-slot-github").active, "an unopened form was constructed");
        const field = findChild(sv, "int-field-gitlab-host-field");
        tryVerify(() => !!field && field.visible && field.activeFocus);
        field.text = "https://gitlab.example.test/pending";
        sv.searchText = "";
        sv.pickedTracker = "jira";
        tryVerify(() => !field.visible && !!findChild(sv, "int-card-jira"));
        sv.pickedTracker = "gitlab";
        tryVerify(() => field.visible);
        compare(findChild(sv, "int-field-gitlab-host-field"), field);
        compare(field.text, "https://gitlab.example.test/pending");
        verify(!findChild(sv, "int-slot-github").active);
    }

    function test_search_provider_lands_on_its_own_host_and_reveals_other_providers() {
        const sv = make();
        sv.pickedTracker = "github";
        for (const [q, id, key] of [["Jira", "jira", "baseUrl"], ["GitLab: Host", "gitlab", "host"],
                                    ["SSO GitLab", "gitlab", "host"], ["Redmine", "redmine", "host"]]) {
            sv.searchText = q;
            const search = findChild(sv, "settings-search");
            search.forceActiveFocus();
            tryVerify(() => sv.resultRows.length > 0, 1000, q);
            compare(sv.resultRows[0].provider, id, q);
            keyClick(Qt.Key_Return);
            tryCompare(sv, "pickedTracker", id);
            const field = findChild(sv, "int-field-" + id + "-" + key + "-field");
            verify(!!field);
            tryVerify(() => field.visible && field.activeFocus, 2400, q + " focus");
            verify(findChild(sv, "int-list-" + id).visible);
            sv.searchText = "";
        }
    }

    function test_provider_list_folds_read_only_and_allows_arrow_navigation() {
        const sv = make();
        sv.openSection("integrations");
        sv.pickedTracker = "jira";
        const jira = findChild(sv, "int-list-jira-click");
        verify(!!jira);
        tryVerify(() => jira.visible);
        verify(!findChild(sv, "int-list-trello").visible);
        verify(!findChild(sv, "int-card-bitbucket"));
        jira.forceActiveFocus();
        keyClick(Qt.Key_Down);
        tryCompare(sv, "pickedTracker", "gitlab");
        verify(findChild(sv, "int-list-gitlab-click").activeFocus);
        findChild(sv, "int-more-click").activated();
        tryVerify(() => findChild(sv, "int-list-trello").visible);
        findChild(sv, "int-more-click").activated();
        tryVerify(() => !findChild(sv, "int-list-trello").visible);
    }

    function test_search_shell_actions_and_neutral_destructive_result() {
        const sv = make();
        let action = "";
        sv.actionRequested.connect(id => { action = id; });
        for (const [q, id] of [["виджеты", "workspace.customize"], ["profiles", "profile.open"],
                               ["рабочее пространство", "workspace.customize"], ["bug", "app.report"]]) {
            sv.searchText = q;
            compare(sv.resultRows[0].command, id, q);
            verify(sv._openFirstMatch());
            compare(action, id);
        }
        verify(!sv.revealItem({kind: "action", command: "app.quit"}));
        sv.searchText = "";
        const item = {section: "data", key: "settings.data.wipe"};
        verify(sv.revealItem(item));
        tryCompare(sv, "_reveal", null, 3000);
        const target = sv._revealTarget(sv._indexEntry(item));
        verify(!!target && target.activeFocus);
    }

    function test_search_everyday_synonyms_find_the_setting() {
        const sv = make();
        for (const [q, key] of [["не беспокоить", "settings.notif.quietHours"],
                               ["резервная копия", "settings.data.backups"],
                               ["хоткеи", "settings.keys.scheme"],
                               ["CalDAV", "settings.cal.ics"], ["Outlook", "settings.cal.ics"]]) {
            sv.searchText = q;
            verify(sv.resultRows.length > 0, q);
            compare(sv.resultRows[0].key, key, q);
        }
    }

    function test_dev_hints_follow_custom_alternate_and_unbound_palette_keys() {
        const sv = make();
        const lang = AppController.language;
        const keys = ["palette.open", "palette.open.alt", "devtools.open"];
        const previous = keys.map(id => AppController.shortcutFor(id));
        try {
            sv.openSection("safety");
            tryVerify(() => !!findChild(sv, "settings-dev-errorMemory"));
            const memory = findChild(sv, "settings-dev-errorMemory");
            const utility = findChild(sv, "settings-dev-utils");
            verify(AppController.setShortcut(keys[0], "Ctrl+F8"));
            for (const locale of ["ru", "en"]) {
                AppController.language = locale;
                tryVerify(() => memory.hint.includes(AppController.keyText("Ctrl+F8")));
                verify(!memory.hint.includes("%1"));
                verify(!utility.label.includes("Ctrl+K"));
            }
            verify(AppController.setShortcut(keys[0], ""));
            verify(I18n.shortcut(keys[1]).length > 0);
            tryVerify(() => memory.hint.includes(I18n.shortcut(keys[1])));
            verify(AppController.setShortcut(keys[1], ""));
            tryCompare(memory, "hint", I18n.t("settings.dev.errorMemory.noKey"));
            verify(AppController.setShortcut(keys[2], ""));
            tryCompare(utility, "hint", I18n.t("settings.dev.utils.noKey"));
        } finally {
            AppController.language = lang;
            keys.forEach((id, i) => AppController.setShortcut(id, previous[i]));
        }
    }

    // The row of Settings > Keys that is recording, if any.
    function _recording(sv) {
        const hint = I18n.t("settings.keys.recordHint");
        const walk = function (it) {
            if (!it) return false;
            if (it.text === hint && it.visible) return true;
            const kids = it.children || [];
            for (let i = 0; i < kids.length; i++) if (walk(kids[i])) return true;
            return false;
        };
        return walk(sv);
    }

    // IDIOT-SHELL-11: Enter answers the conflict box (Replace) instead of
    // being recorded; Backspace clears what was heard and unbinds nothing.
    // IDIOT-SHELL-10: leaving the row stops the recording.
    function test_key_recording_conflict_and_leaving() {
        AppController.resetAllShortcuts();
        const sv = make();
        sv.activeSection = "shortcuts";
        tryVerify(function () { return findChild(sv, "hotkey-chip-palette.open") !== null; }, 3000);
        const chip = findChild(sv, "hotkey-chip-palette.open");
        const taken = AppController.shortcutFor("task.new");
        verify(taken.length > 0);
        chip.forceActiveFocus();
        keyClick(Qt.Key_Return);
        verify(_recording(sv), "Enter did not start recording");
        keyClick(Qt.Key_Backspace);
        verify(AppController.shortcutFor("palette.open").length > 0, "Backspace took the key off");
        verify(_recording(sv));
        keyClick(Qt.Key_N, Qt.ControlModifier);
        tryVerify(function () { return findChild(sv, "settings-keys-conflict").visible; }, 1000, "no conflict box");
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("palette.open"), "Ctrl+N", "Enter did not replace");
        verify(!_recording(sv));
        AppController.resetAllShortcuts();
        wait(50);
        const chip2 = findChild(sv, "hotkey-chip-palette.open");
        chip2.forceActiveFocus();
        keyClick(Qt.Key_Return);
        verify(_recording(sv));
        findChild(sv, "settings-keys-search").forceActiveFocus();
        tryVerify(function () { return !_recording(sv); }, 1000, "the recording stayed armed after focus left");
        AppController.resetAllShortcuts();
    }


    function test_search_opens_the_requested_status_map_and_leaves_its_toggle_working() {
        const sv = make();
        const card = _card(sv, "jira", {
            connected: true, enabled: false, seenStatuses: ["In Progress", "Done"]
        });
        const saved = AppController.appSettingsJson;
        const block = findChild(card, "status-map-jira");
        const toggle = findChild(card, "status-map-toggle-jira");
        block.userOpen = false;
        sv.focusSearch();
        sv.searchText = "статусы Jira";
        compare(sv.resultRows[0].objectName, "status-map-jira");
        keyClick(Qt.Key_Return);
        tryVerify(() => !sv._reveal && block.open && sv._isInside(sv.Window.activeFocusItem, toggle), 3000);
        keyClick(Qt.Key_Space);
        verify(!block.open);
        keyClick(Qt.Key_Escape);
        verify(sv.showResults);
        compare(AppController.appSettingsJson, saved);
    }

    // APP-291: the "statuses → columns" block folds by its heading.
    function test_status_map_folds() {
        const sv = make();
        const card = _card(sv, "jira", {
            clientId: "cid", connected: true,
            seenStatuses: ["In Progress", "Done"]
        });
        tryVerify(function () { return findChild(card, "status-map-combo") !== null; }, 2000);
        const block = findChild(card, "status-map-jira");
        const toggle = findChild(card, "status-map-toggle-jira");
        verify(block.visible && toggle.visible);
        const was = block.open;
        let area = null;
        for (let i = 0; i < toggle.children.length; i++)
            if (toggle.children[i].activated !== undefined) area = toggle.children[i];
        verify(area !== null);
        area.activated();
        compare(block.open, !was);
        compare(findChild(card, "status-map-combo").visible, !was);
        area.activated();
        compare(block.open, was);
    }

    // ─── 0.9 acceptance polish (B6) ───────────────────────────────────

    // A7-3: the options say who checks, and the hint follows the choice:
    // "only by hand" does not promise a check on launch.
    // APP-319: lunch is off by default; switched on, the calendar has it, and
    // its times show to be changed.
    function test_lunch_switch() {
        if (!settingsSaved) { savedSettings = AppController.appSettingsJson; settingsSaved = true; }
        const sv = make();
        sv.activeSection = "calendar";
        tryVerify(function () { return findChild(sv, "settings-lunch") !== null; }, 2000);
        sv.set("calendar", "lunchOn", false);
        compare(AppController.lunch.start, undefined, "off: no lunch");
        verify(!findChild(sv, "settings-lunch-start").visible);
        sv.set("calendar", "lunchOn", true);
        compare(AppController.lunch.start, 13);
        compare(AppController.lunch.end, 14);
        tryVerify(function () { return findChild(sv, "settings-lunch-start").visible; });
        sv.set("calendar", "lunchEnd", "12:00");
        compare(AppController.lunch.start, undefined, "an end before the start is no lunch");
    }

    function test_update_hint_follows_the_choice() {
        if (!settingsSaved) { savedSettings = AppController.appSettingsJson; settingsSaved = true; }
        const sv = make();
        sv.activeSection = "about";
        tryVerify(function () { return findChild(sv, "settings-updates") !== null; }, 2000);
        const row = findChild(sv, "settings-updates");
        sv.set("updates", "autoCheck", false);
        compare(row.status, sv.updatesHint(AppController.updateStatus, false, AppController.manualUpdatesOnly, AppController.updatesFromStore));
        compare(sv.updatesHint("", true), Brand.channelBuild ? I18n.t("settings.about.updates.hint.channel").arg(Brand.channel)
                                                            : I18n.t("settings.about.updates.hint"));
        compare(sv.updatesHint("", false), Brand.channelBuild ? I18n.t("settings.about.updates.hint.channelManual").arg(Brand.channel)
                                                             : I18n.t("settings.about.updates.hint.manual"));
        compare(sv.updatesHint("", true, true), I18n.t("settings.about.updates.manualOnly"));
        compare(sv.updatesHint("", true, true, true), I18n.t("settings.about.updates.store"));
        compare(sv.updatesHint("Checking", true, true), "Checking");
        compare(sv.updatesHint("Up to date", false), "Up to date", "a status in flight wins");
        compare(I18n.dict.en["settings.about.updates.auto"], "Automatically");
        compare(I18n.dict.ru["settings.about.updates.auto"], "Автоматически");
        verify(I18n.dict.en["settings.about.whatsNew.hint"].indexOf("ru/en") < 0);
        verify(I18n.dict.ru["settings.about.whatsNew.hint"].indexOf("ru/en") < 0);
    }

    // A7-6 / A5-26: a backup row says when it was taken the way the rest
    // of the app does, never the raw ISO stamp; the row button that opens
    // the time machine is called that.
    function test_backup_times_are_human() {
        const sv = make();
        sv.activeSection = "data";
        tryVerify(function () { return findChild(sv, "settings-data-root") !== null; }, 2000);
        const data = findChild(sv, "settings-data-root");
        const iso = "2026-10-12T14:45:01";
        const said = data.whenTaken(iso);
        verify(said.indexOf("T14") < 0 && said.indexOf("2026-10-12") < 0, "raw stamp: " + said);
        verify(said.indexOf(I18n.fmtTime(new Date(iso))) >= 0, "no time in " + said);
        const now = new Date();
        compare(data.whenTaken(now.toISOString()), I18n.t("settings.data.today").arg(I18n.fmtTime(now)));
        compare(I18n.dict.en["settings.data.restoreDots"], "Time machine…");
        compare(I18n.dict.ru["settings.data.restoreDots"], "Машина времени…");
    }

    // b-11 (0.9.4, owner) over A6-16: scale and contrast go under "more" as
    // DG-090 has it — the sheet shows four rows at rest; Ctrl +/- still
    // scale from anywhere. A7-11: the window and start-up rows have a group
    // of their own.
    function test_scale_and_contrast_are_folded() {
        const sv = make();
        sv.activeSection = "appearance";
        tryVerify(function () { return findChild(sv, "settings-ui-scale") !== null; }, 2000);
        const more = findChild(findChild(sv, "settings-block-appearance"), "settings-more-toggle").parent;
        verify(!more.open, "the fold is open");
        for (const name of ["settings-ui-scale", "settings-contrast"]) {
            const row = findChild(sv, name);
            verify(_inside(row, more), name + " is not under more");
        }
        verify(findChild(sv, "settings-ui-scale").hint.indexOf(AppController.keyText(AppController.shortcutFor("zoom.in"))) >= 0,
               "the scale hint names the zoom key");
        const appearance = findChild(sv, "settings-block-appearance");
        verify(!_row(appearance, I18n.t("settings.system.startAtLogin")));
        verify(!_row(appearance, I18n.t("settings.system.closeToTray")));
        sv.activeSection = "general";
        tryVerify(() => !!findChild(sv, "settings-general-system"));
        const group = findChild(sv, "settings-general-system");
        for (const id of ["settings-general-close-to-tray", "settings-general-start-at-login", "settings-general-start-minimized"])
            verify(_inside(findChild(sv, id), group), id);
        for (const lang of ["en", "ru"]) {
            const words = I18n.dict[lang];
            verify(words["close.ask.body"].includes(words["settings.section.general.title"] + " → "
                                                     + words["settings.general.system"]));
        }
    }

    // A7-8: after a key is recorded the focus stays on that key, so Tab
    // goes on to the next row instead of starting over at the sidebar.
    function test_focus_stays_on_the_key_just_recorded() {
        AppController.resetAllShortcuts();
        const sv = make();
        sv.activeSection = "shortcuts";
        tryVerify(function () { return findChild(sv, "hotkey-chip-task.copyId") !== null; }, 3000);
        let chip = findChild(sv, "hotkey-chip-task.copyId");
        chip.forceActiveFocus();
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_9, Qt.ControlModifier | Qt.AltModifier);
        compare(AppController.shortcutFor("task.copyId"), "Ctrl+Alt+9");
        tryVerify(function () {
            const c = findChild(sv, "hotkey-chip-task.copyId");
            return c !== null && c.activeFocus;
        }, 1000, "focus left the key just recorded");
        AppController.resetAllShortcuts();
    }

    // Dogfood 2026-10-19: a repo on an SSH dev server is added from host +
    // path, tested first, and a failure says what to do; CODEOWNERS hints
    // have their own switch. Nothing here connects anywhere: the answer is
    // handed in as AppController would send it.
    function test_remote_repo_form_and_code_owners_switch() {
        const sv = make();
        sv.activeSection = "git";
        tryVerify(function () { return findChild(sv, "settings-git-code-owners") !== null; }, 2000);
        verify(findChild(sv, "settings-git-code-owners").checked, "CODEOWNERS hints are on by default");
        findChild(sv, "settings-git-repos").triggered("add");
        tryVerify(function () { return findChild(sv, "settings-git-remote-host") !== null; }, 2000, "no remote form");
        const form = findChild(sv, "settings-git-remote");
        const test = findChild(sv, "settings-git-remote-test");
        verify(!test.enabled, "nothing to test yet");
        findChild(sv, "settings-git-remote-host").text = "me@devbox";
        findChild(sv, "settings-git-remote-path").text = "/srv/app";
        compare(form.entry, "me@devbox:/srv/app");
        verify(form.valid);
        verify(test.enabled);
        form.testedEntry = form.entry;
        form.status = "testing";
        AppController.remoteRepoTested("me@devbox:/srv/app", "auth", "Permission denied (publickey)", "");
        compare(form.status, "auth");
        const status = findChild(sv, "settings-git-remote-status");
        verify(status.text.indexOf(I18n.t("settings.git.remote.err.auth")) === 0, status.text);
        verify(status.text.indexOf("publickey") > 0);
        // Another entry's answer is not this form's.
        AppController.remoteRepoTested("other:/x", "", "", "main");
        compare(form.status, "auth");
        AppController.remoteRepoTested("me@devbox:/srv/app", "", "", "main");
        compare(form.status, "ok");
        compare(status.text, I18n.t("settings.git.remote.ok").arg("main"));
        // Editing the path forgets the old answer.
        findChild(sv, "settings-git-remote-path").text = "/srv/other";
        compare(form.status, "");
    }

    // Dogfood 2026-10-20 item 2: the form says what is wrong as it is typed,
    // shows examples, and takes a port or a whole pasted address.
    function test_remote_repo_form_hints_as_you_type() {
        const sv = make();
        sv.activeSection = "git";
        tryVerify(function () { return findChild(sv, "settings-git-repos") !== null; }, 2000);
        findChild(sv, "settings-git-repos").triggered("add");
        tryVerify(function () { return findChild(sv, "settings-git-remote-host") !== null; }, 2000, "no remote form");
        const form = findChild(sv, "settings-git-remote");
        const host = findChild(sv, "settings-git-remote-host");
        const path = findChild(sv, "settings-git-remote-path");
        const problem = findChild(sv, "settings-git-remote-problem");
        const test = findChild(sv, "settings-git-remote-test");
        const add = findChild(sv, "settings-git-remote-add");
        compare(host.placeholderText, I18n.t("settings.git.remote.hostPh"));
        compare(path.placeholderText, I18n.t("settings.git.remote.pathPh"));
        verify(findChild(sv, "settings-git-remote-examples").text.indexOf("me@dev01:2222") >= 0);
        verify(!problem.visible, "nothing typed, nothing wrong");
        // A pasted web address: said at once, nothing to test or add.
        host.text = "https://gitlab.corp/tel/bts/l2-ref-model";
        compare(form.problem, "web");
        verify(problem.visible);
        compare(problem.text, I18n.t("settings.git.remote.bad.web"));
        verify(!test.enabled);
        verify(!add.enabled);
        host.text = "git@gitlab.corp:tel/bts/l2-ref-model.git";
        compare(form.problem, "forge");
        // A port in the host field.
        host.text = "me@dev01:2222";
        path.text = "~/src/app";
        compare(form.problem, "");
        verify(!problem.visible);
        compare(form.entry, "ssh://me@dev01:2222/~/src/app");
        verify(test.enabled);
        path.text = "C:\\src\\app";
        compare(form.problem, "winPath");
        verify(!test.enabled);
        // The whole address pasted into the host field, path left empty.
        path.text = "";
        host.text = "me@dev01:/srv/app";
        compare(form.entry, "me@dev01:/srv/app");
        verify(add.enabled);
    }

    function _tagFor(item, entry) {
        if (!item) return null;
        if (item.objectName === "settings-git-remote-tag" && item.parent && item.parent.modelData === entry) return item;
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) {
            const f = tc._tagFor(kids[i], entry);
            if (f) return f;
        }
        if (item.contentItem && item.contentItem !== item) return tc._tagFor(item.contentItem, entry);
        return null;
    }

    // Review 2026-10-19: Add works untested and after a failed test (the
    // server may be down right now), then tests, and the row says what it
    // found. The poll goes nowhere: a .invalid host never resolves.
    function test_remote_repo_add_then_tests_on_the_row() {
        const saved = AppController.appSettingsJson;
        try {
            const sv = make();
            sv.activeSection = "git";
            tryVerify(function () { return findChild(sv, "settings-git-repos") !== null; }, 2000);
            findChild(sv, "settings-git-repos").triggered("add");
            tryVerify(function () { return findChild(sv, "settings-git-remote-host") !== null; }, 2000, "no remote form");
            const form = findChild(sv, "settings-git-remote");
            const asked = [];
            form.runTest = function (e) { asked.push(e); };
            findChild(sv, "settings-git-remote-host").text = "me@review-probe.invalid";
            findChild(sv, "settings-git-remote-path").text = "/srv/review-probe";
            const entry = form.entry;
            verify(entry.length > 0 && form.valid, entry);
            // A failed test does not stop Add.
            form.testedEntry = entry;
            AppController.remoteRepoTested(entry, "unreachable", "", "");
            compare(form.status, "unreachable");
            const add = findChild(sv, "settings-git-remote-add");
            verify(add.enabled, "Add waits for a passing test");
            add.activated();
            compare(asked, [entry], "Add did not test what it added");
            let tag = null;
            tryVerify(function () { tag = tc._tagFor(form.parent, entry); return tag !== null; }, 2000, "no row for the added repo");
            verify(tag.text.indexOf(I18n.t("settings.git.remote.testing")) > 0, tag.text);
            AppController.remoteRepoTested(entry, "auth", "Permission denied (publickey)", "");
            verify(tag.text.indexOf(I18n.t("settings.git.remote.err.auth")) > 0, tag.text);
            verify(tag.text.indexOf("publickey") > 0, tag.text);
            compare(tag.color, Theme.danger);
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    // Dogfood 2026-10-20 #10: About says which build runs — "Stable 0.9.5",
    // never "stable" on a feature build — and has a Channel row.
    function test_about_names_the_build() {
        const sv = make();
        sv.activeSection = "about";
        tryVerify(function () { return findChild(sv, "settings-section-sub-about") !== null; }, 2000);
        const sub = findChild(sv, "settings-section-sub-about");
        compare(sub.text, Brand.buildLine());
        verify(sub.text.indexOf("%1") < 0);
        if (Brand.channelBuild) {
            verify(sub.text.indexOf(AppController.buildSha) >= 0, sub.text);
        } else {
            verify(sub.text.indexOf(AppController.appVersion) >= 0, sub.text);
            compare(sub.text, I18n.t("build.stable").arg(AppController.appVersion));
        }
        verify(findChild(sv, "settings-about-channel") !== null);
        compare(sv.updatesHint("", true), Brand.channelBuild
                ? I18n.t("settings.about.updates.hint.channel").arg(Brand.channel)
                : I18n.t("settings.about.updates.hint"));
    }

    function test_help_only_opens_available_destinations() {
        const sv = make();
        const savedView = AppController.currentView;
        const savedRetro = AppController.devTools.retrospective !== false;
        const actions = [];
        sv.actionRequested.connect((id) => actions.push(id));
        try {
            AppController.setDevToolSetting("retrospective", false);
            sv.openHelp("help-retro");
            const reader = findChild(sv, "settings-help-reader");
            tryCompare(reader, "opened", true);
            const doc = reader.contentItem.item;
            compare(doc.sections.find((s) => s.anchor === "help-retro").show, "settings:safety");
            for (const id of ["sync.all", "app.quit", "retro.open", "settings:unknown", "unknown"]) {
                doc.showRequested(id);
                verify(reader.visible);
                compare(AppController.currentView, savedView);
            }
            doc.reset("help-capture");
            doc.openCurrent();
            tryCompare(reader, "visible", false);
            tryVerify(() => actions.length === 1);
            compare(actions[0], "quick-capture");
        } finally {
            AppController.setDevToolSetting("retrospective", savedRetro);
            AppController.currentView = savedView;
        }
    }

    // Dogfood 2026-10-20 #12: the guide opens on a part, Esc clears its
    // search and then closes it, and "Show" goes to that screen.
    function test_help_reader_keys() {
        const sv = make();
        const savedView = AppController.currentView;
        sv.openHelp("help-notes");
        const reader = findChild(sv, "settings-help-reader");
        tryCompare(reader, "opened", true);
        // The guide is built the first time it is read (a Loader).
        const doc = reader.contentItem.item;
        verify(doc, "the guide is built on open");
        compare(doc.currentAnchor, "help-notes");
        doc.focusSearch();
        doc.query = "календарь";
        keyClick(Qt.Key_Escape);
        compare(doc.query, "");
        verify(reader.visible, "the first Esc only clears the search");
        keyClick(Qt.Key_Escape);
        tryCompare(reader, "visible", false);
        sv.openHelp("help-git");
        tryCompare(reader, "opened", true);
        doc.showRequested("settings:git");
        tryCompare(reader, "visible", false);
        compare(sv.activeSection, "git");
        sv.openHelp("");
        tryCompare(reader, "opened", true);
        doc.showRequested("notes");
        tryCompare(reader, "visible", false);
        compare(AppController.currentView, "notes");
        AppController.currentView = savedView;
    }

    // ─── Mockups 5A / 21 (dogfood 2026-10-22) ─────────────────────────
    function _notif() {
        if (!settingsSaved) { savedSettings = AppController.appSettingsJson; settingsSaved = true; }
        const sv = make();
        sv.activeSection = "notifications";
        tryVerify(function () { return findChild(sv, "settings-ci-failed") !== null; }, 2000);
        return sv;
    }

    // The switch is the reference's: on = the accent track and a knob in
    // the text-on-accent colour (dark on lavender); off = a hairline track.
    function test_switch_knob_uses_text_on_accent_when_on() {
        const sv = _notif();
        sv.set("notifications", "ciFailed", true);
        const sw = findChild(sv, "settings-ci-failed-switch");
        verify(sw !== null && sw.visible, "no switch on the CI row");
        const knob = findChild(sw, "switch-knob");
        compare(sw.width, Theme.px(36));
        compare(sw.height, Theme.px(20));
        compare(knob.width, Theme.px(16));
        compare(sw.color, Theme.accent);
        compare(knob.color, Theme.textOnAccent);
        sv.set("notifications", "ciFailed", false);
        compare(knob.color, Theme.switchKnobOff);
        compare(sw.color.a, 0);
        compare(sw.border.color, Theme.switchOffLine);
        tryCompare(knob, "x", Theme.px(2));
    }

    // A row whose options are only on and off is a switch, not two buttons;
    // a click on the row or Space on it flips it.
    function test_on_off_rows_are_switches() {
        const sv = _notif();
        for (const name of ["settings-ci-failed", "settings-ci-passed", "settings-sound-enabled",
                            "settings-task-block-reminders"]) {
            const row = findChild(sv, name);
            verify(row.asSwitch, name + " is not a switch");
            verify(findChild(row, name + "-switch").visible, name + ": no switch drawn");
            const vm = findChild(row, name + "-value");
            verify(vm === null || !vm.visible, name + ": still shows a value");
        }
        // "За 24 ч / Выкл" says more than on: it keeps its value.
        verify(!findChild(sv, "settings-notif-deadlines").asSwitch);
        const row = findChild(sv, "settings-ci-passed");
        sv.set("notifications", "ciPassed", true);
        row.clicked();
        compare(sv.settings.notifications.ciPassed, false);
        row.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Space);
        compare(sv.settings.notifications.ciPassed, true);
    }

    // Any other choice shows its value; Enter opens the menu on the current
    // option, Down and Enter pick the next, Esc closes and keeps the row.
    function test_value_row_opens_menu_and_picks_by_keyboard() {
        const sv = _notif();
        sv.set("notifications", "meetingReminders", true);
        sv.set("notifications", "meetingLead", 15);
        const vm = findChild(sv, "settings-notif-meetings-value");
        verify(vm !== null && vm.visible, "no value on the meetings row");
        compare(vm.text, sv.opt(I18n.t("settings.notif.lead15")));
        vm.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(function () { return vm.menu.opened; }, 1000, "Enter did not open the menu");
        // The options in their own order.
        const names = [];
        for (let i = 0; i < vm.menu.count; i++) names.push(vm.menu.itemAt(i).objectName.replace("settings-notif-meetings-", ""));
        compare(names.join(","), "15,5,0,off");
        compare(vm.menu.currentIndex, 0, "the menu does not start on the current value");
        const item = findChild(vm.menu, "settings-notif-meetings-15");
        verify(item !== null && item.checked, "the current value is not checked");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryVerify(function () { return !vm.menu.visible; }, 1000);
        compare(sv.settings.notifications.meetingLead, 5);
        tryVerify(function () { return vm.activeFocus; }, 1000, "the pick did not give the row the keyboard back");
        keyClick(Qt.Key_Space);
        tryVerify(function () { return vm.menu.opened; }, 1000, "Space did not open the menu");
        keyClick(Qt.Key_Escape);
        tryVerify(function () { return !vm.menu.visible; }, 1000, "Esc did not close the menu");
        compare(sv.settings.notifications.meetingLead, 5);
        tryVerify(function () { return vm.activeFocus; }, 1000, "Esc did not give the row the keyboard back");
    }
}
