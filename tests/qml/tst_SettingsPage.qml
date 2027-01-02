// Settings with Tweaks merged in (APP-270), one section on screen at a time
// (dogfood 2026-10-21): the nav switches the page, the keyboard goes into a
// page and back, search finds a single setting in any section and opens its
// page and fold, labels keep their one line, and the old Tweaks values
// (theme, density, reduced motion) read the same after the move.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/SettingsIndex.js" as Idx

TestCase {
    id: tc
    name: "SettingsPage"
    when: windowShown
    visible: true
    width: 1000
    height: 640

    Item {
        id: host
        anchors.fill: parent
        // Keys that got past the page (and a modal over it).
        property int leaked: 0
        Keys.onPressed: (event) => host.leaked++
    }

    property string _saved: ""
    property string _theme: ""
    property string _density: ""
    function initTestCase() {
        _saved = AppController.appSettingsJson;
        _theme = AppController.theme;
        _density = AppController.density;
    }
    function cleanup() {
        AppController.appSettingsJson = _saved;
        AppController.theme = _theme;
        AppController.density = _density;
    }

    function make() {
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { anchors.fill: parent }', host);
        verify(sv !== null);
        return sv;
    }
    function block(sv, id) { return findChild(sv, "settings-block-" + id); }
    Component { id: panelSettings; SettingsView { width: 336; height: 510 } }
    function scroller(sv) {
        let fl = block(sv, "appearance").parent;
        while (fl && fl.contentY === undefined) fl = fl.parent;
        return fl;
    }

    function test_overview_heading_opens_its_settings_without_changing_the_value() {
        const sv = make();
        const theme = AppController.theme;
        const scheme = AppController.keymapScheme;
        for (const id of ["appearance", "shortcuts", "notifications"]) {
            verify(sv.openSection("general"));
            const jump = findChild(sv, "settings-general-visit-" + id);
            tryVerify(() => jump && jump.visible && jump.width > Theme.px(70));
            jump.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryVerify(() => sv.activeSection === id && sv._isInside(sv.Window.activeFocusItem, block(sv, id)));
            compare(AppController.theme, theme);
            compare(AppController.keymapScheme, scheme);
        }
    }

    function test_release_tour_opens_one_destination_only_after_closing() {
        const dialog = createTemporaryQmlObject("import TodoCpp; WhatsNewDialog {}", host);
        const requests = [];
        dialog.actionRequested.connect(command => requests.push([command, dialog.visible]));
        dialog.open();
        tryVerify(() => dialog.opened);
        dialog.visit("unknown");
        verify(dialog.opened);
        const visit = findChild(dialog.contentItem, "whats-new-visit-view.today");
        verify(!!visit);
        mouseClick(visit);
        dialog.visit("view.board");
        tryCompare(dialog, "visible", false);
        tryVerify(() => requests.length === 1);
        compare(requests[0][0], "view.today");
        compare(requests[0][1], false);
        dialog.open();
        tryVerify(() => dialog.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        compare(requests.length, 1);
    }

    function test_jump_to_search_results_and_return_to_the_query() {
        const sv = make();
        sv.focusSearch();
        const search = findChild(sv, "settings-search");
        sv.searchText = "theme";
        const results = findChild(sv, "settings-result-list");
        tryVerify(() => results.count > 1 && search.activeFocus);
        keyClick(Qt.Key_Down, Qt.ControlModifier);
        tryVerify(() => results.activeFocus && results.currentIndex === 0);
        keyClick(Qt.Key_Down);
        tryCompare(results, "currentIndex", 1);
        keyClick(Qt.Key_Up);
        tryCompare(results, "currentIndex", 0);
        keyClick(Qt.Key_Up);
        verify(search.activeFocus);
        compare(search.text, "theme");
        compare(search.selectedText, "theme");
    }

    function test_short_window_keeps_tab_and_backtab_on_screen() {
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { width: 802; height: 480 }', host);
        const body = scroller(sv);
        const nav = findChild(sv, "settings-nav-scroll");
        const first = findChild(sv, "settings-nav-general");
        const fold = findChild(block(sv, "general"), "settings-more-click");
        waitForRendering(sv);
        function inView(item, area) {
            const pos = item.mapToItem(area, 0, 0);
            return pos.y >= -1 && pos.y + item.height <= area.height + 1
                && pos.x >= -1 && pos.x + item.width <= area.width + 1;
        }
        first.forceActiveFocus(Qt.TabFocusReason);
        for (let i = 0; i < 40 && !fold.activeFocus; ++i) {
            keyClick(Qt.Key_Tab);
            const f = sv.Window.activeFocusItem;
            verify(f && sv._isInside(f, body), "focus left the page before its last control");
            tryVerify(() => inView(f, body), 500, "down " + f.objectName);
        }
        verify(fold.activeFocus && body.contentY > 0);
        for (let i = 0; i < 40 && !first.activeFocus; ++i) {
            keyClick(Qt.Key_Backtab, Qt.ShiftModifier);
            const f = sv.Window.activeFocusItem;
            if (first.activeFocus) break;
            verify(f && sv._isInside(f, body));
            tryVerify(() => inView(f, body), 500, "up " + f.objectName);
        }
        verify(first.activeFocus);
        for (let i = 0; i < sv.navSections.length; ++i) {
            if (i) keyClick(Qt.Key_Down);
            const row = findChild(sv, "settings-nav-" + sv.navSections[i].id);
            tryVerify(() => row.activeFocus && inView(row, nav), 800, row.objectName);
        }
        verify(nav.contentY > 0);
        sv.focusSearch();
        sv.searchText = "e";
        keyClick(Qt.Key_Down);
        tryCompare(nav, "contentY", 0);
        verify(findChild(sv, "settings-nav-all-click").activeFocus);
    }

    function test_small_window_uses_one_tracker_form_below_the_list() {
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { width: 767; height: 520 }', host);
        sv.pickedTracker = "gitlab";
        sv.openSection("integrations");
        const list = findChild(sv, "int-list");
        const card = findChild(sv, "int-card-gitlab");
        const body = scroller(sv);
        tryVerify(() => list.columns > 1 && card.width >= list.width - 1);
        verify(card.mapToItem(list, 0, 0).y >= list.height - 1);
        const field = findChild(card, "int-field-gitlab-host-field");
        verify(!!field);
        const name = "https://gitlab.example.test/pending";
        field.text = name;
        // The layout breakpoint belongs to the available form width and
        // the user's scale. 1000 logical pixels can still be a small form.
        sv.width = Theme.px(1240);
        tryVerify(() => list.columns === 1 && card.mapToItem(list, 0, 0).x >= list.width - 1);
        verify(card.mapToItem(body, card.width, 0).x <= body.width + 1);
        compare(findChild(sv, "int-field-gitlab-host-field"), field);
        compare(field.text, name);
    }

    function test_minimum_width_keeps_search_and_all_sections_reachable() {
        setScale(1.5);
        const sv = createTemporaryObject(panelSettings, host);
        const toggle = findChild(sv, "settings-sections-toggle");
        const nav = findChild(sv, "settings-nav-scroll");
        const body = scroller(sv);
        verify(sv.singlePane && toggle.visible && !nav.visible && body.visible);
        toggle.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => nav.visible && findChild(sv, "settings-nav-general").activeFocus);
        keyClick(Qt.Key_Down);
        verify(findChild(sv, "settings-nav-appearance").activeFocus);
        keyClick(Qt.Key_Escape);
        verify(!nav.visible && toggle.activeFocus && body.visible);
        compare(sv.activeSection, "general");
        mouseClick(toggle);
        tryVerify(() => nav.visible);
        mouseClick(findChild(sv, "settings-nav-calendar"));
        tryVerify(() => !nav.visible && body.visible && sv.activeSection === "calendar");
        sv.focusSearch();
        sv.searchText = "GitLab CI";
        const results = findChild(sv, "settings-result-list");
        keyClick(Qt.Key_Down);
        tryVerify(() => results.activeFocus && results.visible);
        keyClick(Qt.Key_Return);
        tryVerify(() => !sv._reveal && sv.pickedTracker === "gitlab"
            && findChild(sv, "int-field-gitlab-host-field").activeFocus);
        verify(sv.handleBack());
        verify(results.visible && results.activeFocus);
        verify(sv.handleBack());
        verify(findChild(sv, "settings-search").activeFocus);
        sv.width = 1000;
        tryVerify(() => !toggle.visible && body.visible && nav.visible);
    }

    function test_tracker_header_roles_and_result_title_survive_large_text() {
        setScale(1.5);
        const sv = createTemporaryObject(panelSettings, host);
        const account = "dev.engineering-platform-team@company.example.test";
        const integrations = {};
        for (const p of sv.visibleProviders) {
            if (p.archiveOnly) continue;
            integrations[p.id] = {account, connected:true, autoSync:false, enabled:false};
            if (p.reviewEnabledKey) integrations[p.id][p.reviewEnabledKey] = true;
        }
        sv.settings = Object.assign({}, sv.settings, {integrations});
        sv.pickedTracker = "github";
        sv.openSection("integrations");
        const before = AppController.appSettingsJson;
        function fits(item, parent) {
            if (!item || !item.visible || item.width <= 0 || item.height <= 0) return false;
            const pt = item.mapToItem(parent, 0, 0);
            return pt.x >= -1 && pt.x + item.width <= parent.width + 1;
        }
        for (const [width, id, key] of [[336, "github", "prRoles"], [618, "gitlab", "roles"], [768, "github", "prRoles"]]) {
            sv.searchText = "";
            sv.width = width;
            sv.pickedTracker = id;
            const form = findChild(sv, "int-card-" + id);
            const state = findChild(form, "int-card-state");
            tryVerify(() => fits(state, sv) && state.lineCount > 0 && state.lineCount <= 6, 2500, id);
            if (!sv.singlePane) tryVerify(() => !findChild(sv, "settings-nav-title-integrations").truncated);
            for (const prefix of ["int-enable-", "int-disconnect-", "int-sync-", "int-profile-choice-"]) {
                const item = findChild(form, prefix + id + (prefix === "int-profile-choice-" ? "-value" : ""));
                tryVerify(() => fits(item, form) && fits(item, sv), 1500, prefix + id);
            }
            sv.focusSearch();
            sv.searchText = I18n.t("settings.int.review." + key);
            const entry = sv.resultRows[0];
            compare(entry.provider, id);
            const title = () => findChild(sv, "settings-result-title-" + entry.id);
            tryVerify(() => fits(title(), sv) && !title().truncated && title().text.toLowerCase().includes(id));
            keyClick(Qt.Key_Return);
            tryVerify(() => !sv._reveal && findChild(form, "int-review-role-" + id + "-author-click").activeFocus);
            const roleRow = findChild(form, "int-review-roles-" + id);
            for (const role of ["author", "assignee", "reviewer"]) {
                const chip = findChild(roleRow, "int-review-role-" + id + "-" + role);
                verify(fits(chip, roleRow), role);
                const pos = chip.mapToItem(sv, 0, 0);
                verify(pos.y >= -1 && pos.y + chip.height <= sv.height + 1, role);
            }
        }
        compare(AppController.appSettingsJson, before);
    }

    function test_zoom_and_language_updates_reflow_visible_controls_at_minimum_width() {
        const language = AppController.language;
        const sv = createTemporaryObject(panelSettings, host);
        const body = scroller(sv);
        function fits(name) {
            const item = findChild(sv, name);
            if (!item || !item.visible || item.width < 1) return false;
            const pt = item.mapToItem(body, 0, 0);
            return pt.x >= -1 && pt.x + item.width <= body.width + 1;
        }
        try {
            for (const [scale, lang] of [[1, "ru"], [1.5, "en"], [1.5, "ru"]]) {
                AppController.language = lang;
                setScale(scale);
                for (const [section, checks] of [
                    ["general", ["settings-general-theme-system"]],
                    ["tasks", ["settings-column-stage", "settings-column-menu"]],
                    ["calendar", ["settings-workday-6", "settings-workday-7"]],
                    ["data", ["settings-backups-restore-click", "settings-sync-now-sync-click"]],
                    ["help", ["settings-help-hints-mode-off"]]
                ]) {
                    sv.openSection(section);
                    for (const name of checks) tryVerify(() => fits(name), 1500, name + " " + lang + " " + scale);
                    if (section === "tasks") {
                        const stage = findChild(sv, "settings-column-stage");
                        tryVerify(() => stage.width > Theme.px(100)
                            && stage.options[stage.currentIndex].value === stage.value);
                    }
                }
            }
        } finally {
            AppController.language = language;
        }
    }

    function test_column_editing_and_deletion_use_the_board_workflow() {
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { width: 720; height: 520 }', host);
        let asked = null;
        sv.settingsBus = { requestDeleteColumn: (id, name) => asked = { id, name } };
        sv.openSection("tasks");
        const status = AppController.statuses[0];
        const row = findChild(sv, "settings-column-" + status.id);
        verify(row && row.visible);
        waitForRendering(sv);
        const stage = findChild(row, "settings-column-stage");
        const more = findChild(row, "settings-column-menu");
        verify(stage.mapToItem(row, 0, 0).x >= 0);
        verify(more.mapToItem(row, more.width, 0).x <= row.width + 1);
        row.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_F2);
        const editor = findChild(row, "settings-column-rename-field");
        tryVerify(() => editor.visible && editor.activeFocus);
        editor.text = "Not saved";
        verify(sv.handleBack());
        tryVerify(() => !editor.visible && row.activeFocus);
        compare(AppController.statuses[0].name, status.name);
        const action = findChild(row, "settings-column-wip");
        action.activated();
        const limit = findChild(row, "settings-column-wip-field");
        tryVerify(() => limit.visible && limit.activeFocus);
        limit.text = "";
        verify(limit.acceptableInput);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !limit.visible && action.activeFocus);
        const initial = AppController.statuses.length;
        verify(initial > 1);
        row.requestDelete();
        compare(asked.id, status.id);
        compare(asked.name, status.name);
        compare(AppController.statuses.length, initial);
    }

    function test_suggested_stage_note_preserves_literal_column_names() {
        const sv = make();
        sv.openSection("tasks");
        const note = findChild(sv, "settings-columns-guessed");
        const original = AppController.statuses[0];
        const title = "Ops <b> & %2";
        try {
            AppController.renameStatus(original.id, title);
            // Simulate an upgrade that inferred the first column's stage.
            let page = note.parent;
            while (page && page.guessed === undefined) page = page.parent;
            verify(!!page);
            page.guessed = [original.id];
            tryVerify(() => note.visible);
            verify(note.text.includes("Ops &lt;b&gt; &amp; %2"), note.text);
            compare(note.text.split('<a href="check">').length, 2);
            note.linkActivated("check");
            tryVerify(() => findChild(sv, "settings-column-" + original.id).activeFocus);
        } finally {
            AppController.renameStatus(original.id, original.name);
            AppController.clearPendingUndo();
        }
    }

    function test_column_draft_survives_navigation_and_does_not_follow_the_other_profile() {
        const owner = AppController.activeProfileId;
        const sv = make();
        const status = AppController.statuses[0];
        const row = () => findChild(sv, "settings-column-" + status.id);
        const editor = () => row() ? findChild(row(), "settings-column-rename-field") : null;
        sv.openSection("tasks");
        row().forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_F2);
        tryVerify(() => editor().activeFocus);
        keyClick(Qt.Key_Q);
        keyClick(Qt.Key_Z);
        const typed = editor().text;
        verify(typed.length === 2);
        sv.openSection("general");
        sv.openSection("tasks");
        tryVerify(() => editor().visible && editor().text === typed);

        const other = AppController.createProfile("Temporary columns " + Date.now(), "");
        verify(other && other !== owner);
        try {
            tryCompare(AppController, "activeProfileId", other);
            verify(!editor() || !editor().visible);
            AppController.activeProfileId = owner;
            tryVerify(() => !!editor() && editor().visible && editor().text === typed);
            editor().forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !editor().visible);
            compare(AppController.statuses[0].name, status.name);
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
        }
    }

    function test_palette_index_preserves_order_and_provider_scope() {
        const sv = make();
        sv.searchText = "theme";
        const items = sv.searchIndex;
        const index = Idx.destinationIndex(items);
        for (const q of ["", "th", "THE", "them", "theme", "  ТЁМНАЯ  ", "светлая тема", "тема светлая",
                         "Focus", "backup", "restore", "авто", "git", "gitlab", "Jira permissions",
                         "писать в Jira", "token GitLab", "подключить github", "zqxlook"]) {
            const keys = hit => [hit.item.id, hit.item.provider || "", hit.exact];
            compare(Idx.indexedDestinations(index, q).map(keys), Idx.destinations(items, q).map(keys), q);
        }
    }

    function test_palette_targets_theme_and_available_providers_by_intent() {
        const sv = make();
        sv.searchText = "theme";
        const index = sv.searchIndex;
        for (const q of ["тема", "тёмная тема", "темная тема", "светлая тема", "light theme", "dark theme"]) {
            const destinations = Idx.destinations(index, q);
            verify(destinations.length > 0 && destinations[0].exact, q);
            compare(destinations[0].item.key, "settings.appearance.theme", q);
        }
        for (const q of ["писать в Jira", "Jira permissions"]) {
            const destinations = Idx.destinations(index, q);
            verify(destinations.length > 0 && destinations[0].exact, q);
            compare(destinations[0].item.key, "settings.trk.group.access");
            compare(destinations[0].item.provider, "jira");
        }
        for (const provider of sv.visibleProviders) {
            for (const q of ["подключить " + provider.name, "connect " + provider.name]) {
                const destinations = Idx.destinations(index, q);
                if (provider.archiveOnly) {
                    verify(!destinations.some(d => d.item.provider === provider.id));
                    continue;
                }
                verify(destinations.length > 0 && destinations[0].exact, q);
                compare(destinations[0].item.provider, provider.id);
                compare(destinations[0].item.objectName, "int-card-" + provider.id);
            }
        }
    }

    function test_provider_names_in_search_and_palette_pick_the_same_control() {
        const sv = make();
        const integrations = {
            jira: {connected: true, seenStatuses: ["In Progress"]},
            gitlab: {connected: true, projectStatuses: {core: [{name:"QA"}]}},
            github: {connected: true}, redmine: {connected: false, statusMap: {Test: "todo"}}
        };
        sv.settings = Object.assign({}, sv.settings, {integrations});
        sv.pickedTracker = "redmine";
        const saved = AppController.appSettingsJson;
        const before = JSON.stringify(sv.settings);
        for (const [q, id, key, target] of [
            ["GitLab CI", "gitlab", "settings.trk.ci", "int-ci-gitlab"],
            ["CI GitHub", "github", "settings.trk.ci", "int-ci-github"],
            ["смена статуса jira", "jira", "settings.integrations.writeStatus", "int-write-status-jira"],
            ["Jira comments", "jira", "settings.trk.writeComments", "int-write-comments-jira"],
            ["перезапуск CI GitLab", "gitlab", "settings.trk.writeCi", "int-write-ci-gitlab"],
            ["GitLab перезапуск CI", "gitlab", "settings.trk.writeCi", "int-write-ci-gitlab"],
            ["comments Jira", "jira", "settings.trk.writeComments", "int-write-comments-jira"],
            ["CI retry GitLab", "gitlab", "settings.trk.writeCi", "int-write-ci-gitlab"]
        ]) {
            sv.searchText = q;
            const hit = sv.resultRows[0];
            const destination = Idx.destinations(sv.searchIndex, q)[0];
            verify(hit && destination && destination.exact, q);
            compare(hit.key, key, q);
            compare(hit.provider, id, q);
            compare(destination.item.provider, id, q);
            compare(destination.item.addressedTitle, hit.addressedTitle, q);
            verify(hit.addressedTitle.toLowerCase().includes(id), q);
            verify(sv.revealItem(destination.item), q);
            tryVerify(() => !sv._reveal && isInside(sv.Window.activeFocusItem, findChild(sv, target)), 3000, q);
            compare(sv.pickedTracker, id);
            compare(findChild(sv, target).searchMark, 1, q);
        }
        compare(Idx.statusProviders(integrations), "gitlab jira");
        compare(Idx.destinations(sv.searchIndex, "статусы Jira")[0].item.objectName, "status-map-jira");
        compare(Idx.destinations(sv.searchIndex, "GitLab status mapping")[0].item.objectName, "status-map-gitlab");
        verify(!sv.searchIndex.some(e => e.objectName === "status-map-redmine"
            || e.objectName === "status-map-github"));
        compare(JSON.stringify(sv.settings), before);
        compare(AppController.appSettingsJson, saved);
    }

    function test_disabled_settings_reveal_their_switch_without_enabling_it() {
        const sv = make();
        sv.settings = sv._mergeDefaults({integrations: {github: {connected: true}}});
        const before = JSON.stringify(sv.settings);
        const saved = AppController.appSettingsJson;
        for (const [key, target] of [
            ["settings.sound.volume", "settings-sound-enabled"],
            ["settings.notif.taskBlockLead", "settings-task-block-reminders"],
            ["settings.cal.lunchEnd", "settings-lunch"],
            ["settings.net.proxyHost", "settings-net-proxy-mode"],
            ["settings.sync.files", "settings-sync-remote"],
            ["settings.int.review.prRoles", "int-review-pull-github"]
        ]) {
            sv.focusSearch();
            sv.searchText = I18n.t(key);
            compare(sv.resultRows[0].key, key);
            keyClick(Qt.Key_Return);
            tryVerify(() => !sv._reveal && isInside(sv.Window.activeFocusItem, findChild(sv, target)), 3000, key);
            const row = findChild(sv, target);
            verify(row.visible && row.enabled, key);
            compare(row.searchMark, 1, key);
            keyClick(Qt.Key_Escape);
            verify(sv.showResults, key);
        }
        compare(JSON.stringify(sv.settings), before);
        compare(AppController.appSettingsJson, saved);
    }

    function test_enabled_child_in_a_fold_takes_precedence_over_the_switch() {
        const sv = make();
        const saved = AppController.appSettingsJson;
        sv.settings = sv._mergeDefaults({sound:{enabled:true, meetingChimes:false}});
        for (const [key, target] of [
            ["settings.sound.volume", "settings-sound-volume"],
            ["settings.sound.meetingMinutes", "settings-sound-meeting"]
        ]) {
            verify(sv.revealItem({section:"notifications", key}));
            tryVerify(() => !sv._reveal && isInside(sv.Window.activeFocusItem, findChild(sv, target)), 3000, key);
        }
        compare(AppController.appSettingsJson, saved);
    }

    function test_search_phrases_in_both_languages() {
        const lang = AppController.language;
        const sv = make();
        try {
            for (const locale of ["ru", "en"]) {
                AppController.language = locale;
                for (const [q, key] of [
                    ["автоплан", "settings.cal.autoFocus"], ["блок времени", "settings.cal.autoFocus"],
                    ["расписание", "settings.cal.autoFocus"], ["при старте", "settings.system.startAtLogin"],
                    ["горячая клавиша", "settings.keys.scheme"], ["quick capture", "shortcuts:key:quick-capture"],
                    ["погружение", "settings.safety.immersion"], ["focus settings", "settings.safety.immersion"],
                    ["помидор", "settings.safety.immersion"], ["pomodoro", "settings.safety.immersion"],
                    ["режим фокуса", "settings.safety.immersion"], ["клавиша погружения", "shortcuts:key:focus.immersion"],
                    ["meetings in focus", "settings.safety.immersionPassMeetings"],
                    ["напоминание", "settings.notif.desktopNotif"], ["reminder", "settings.notif.desktopNotif"],
                    ["резервное   копирование", "settings.data.backups"], ["backup", "settings.data.backups"],
                    ["обновить приложение", "settings.about.updates"], ["обновлять задачи", "settings.trk.live"],
                    ["диагностика", "settings.about.logs"], ["diagnostics", "settings.about.logs"],
                    ["тормозит", "settings.about.logs"], ["performance", "settings.about.logs"],
                    ["синхронизировать данные", "settings.sync.group"], ["писать в jira", "settings.trk.group.access"]
                ]) {
                    sv.searchText = q;
                    const hit = sv.resultRows[0];
                    verify(!!hit, locale + " " + q);
                    compare(hit.key || hit.id, key, locale + " " + q);
                }
                compare(sv.resultRows[0].provider, "jira");
                verify(!sv.searchIndex.some(it => /%[1-9]/.test(it.hint || "")), "raw formatting token in search results");
                sv.searchText = "настроить холодильник";
                verify(!sv.resultRows.length);
            }
        } finally {
            AppController.language = lang;
        }
    }

    function test_nested_key_filter_and_recording_return_one_level_at_a_time() {
        const sv = make();
        sv.openSection("shortcuts");
        const filter = findChild(sv, "settings-keys-search");
        filter.forceActiveFocus();
        filter.text = "zz-no-key";
        tryVerify(() => findChild(sv, "settings-keys-empty").visible);
        keyClick(Qt.Key_Escape);
        compare(filter.text, "");
        verify(filter.activeFocus);
        filter.text = "zz-no-key";
        sv.focusSearch();
        sv.searchText = "quick capture";
        keyClick(Qt.Key_Return);
        const row = findChild(sv, "settings-key-quick-capture");
        tryVerify(() => !!row && sv._isInside(sv.Window.activeFocusItem, row), 3000);
        compare(filter.text, "");
        verify(sv.handleBack());
        verify(sv.showResults);
        verify(sv.handleBack());
        compare(sv.searchText, "");
        verify(findChild(sv, "settings-search").activeFocus);
        verify(!sv.handleBack());
    }

    function test_escape_discards_the_pending_field_before_navigation() {
        const sv = make();
        sv.openSection("tasks");
        const row = sv._findSettingItem({section: "tasks", key: "settings.tasks.idPrefix"});
        const old = row.value;
        row.control.forceActiveFocus();
        row.control.text = "NEW";
        keyClick(Qt.Key_Escape);
        compare(row.value, old);
        compare(row.control.text, old);
        verify(row.control.activeFocus);
        keyClick(Qt.Key_Escape);
        verify(findChild(sv, "settings-nav-tasks").activeFocus);
    }

    function test_every_section_is_on_one_page_general_first() {
        const sv = make();
        // Основное, then the look (mockup 5A).
        compare(sv.sections[0].id, "general");
        compare(sv.sections[1].id, "appearance");
        verify(sv.sections.every((s) => s.id !== "cpp"), "the unused C++ stub is still listed");
        for (let i = 0; i < sv.sections.length; i++)
            verify(block(sv, sv.sections[i].id) !== null, "no block for " + sv.sections[i].id);
        // The page lists them in nav order.
        const order = sv._blocks().map((b) => b.sectionId);
        compare(order.join(","), sv.sections.map((s) => s.id).join(","));
        // No profile section (DG-101): the sheets have none.
        verify(sv.sections.findIndex((s) => s.id === "profile") < 0);
    }

    function visibleBlocks(sv) { return sv._blocks().filter((b) => b.visible).map((b) => b.sectionId); }
    function isInside(item, ancestor) {
        for (let p = item; p; p = p.parent)
            if (p === ancestor) return true;
        return false;
    }

    // Dogfood 2026-10-21: one section per screen, not one long scroll.
    function test_one_section_on_screen_at_a_time() {
        const sv = make();
        compare(visibleBlocks(sv).join(","), "general");
        for (let i = 0; i < sv.sections.length; i++) {
            const id = sv.sections[i].id;
            sv.activeSection = id;
            compare(visibleBlocks(sv).join(","), id);
        }
    }

    // Сеть: the manual proxy's rows only in manual mode, the
    // choice written to `network`, and a setting there found by search.
    function test_network_page_follows_the_proxy_mode() {
        const sv = make();
        sv.activeSection = "network";
        compare(visibleBlocks(sv).join(","), "network");
        const host = findChild(sv, "settings-net-proxy-host");
        verify(host !== null, "no proxy host row");
        verify(!host.visible, "a host row for the system proxy");
        verify(findChild(sv, "settings-net-trust-none").visible, "the empty trusted-servers line");
        sv.set("network", "proxyMode", "manual");
        tryVerify(() => host.visible, 2000, "manual mode shows the host");
        compare(JSON.parse(AppController.appSettingsJson).network.proxyMode, "manual");
        compare(AppController.networkStatus().proxyProblem, "noHost");
        sv.set("network", "proxyHost", "proxy.corp.local");
        sv.set("network", "proxyPort", 3128);
        compare(AppController.networkStatus().proxyProblem, "");
        sv.set("network", "proxyMode", "none");
        tryVerify(() => !findChild(sv, "settings-net-proxy-user").visible, 2000, "no user for no proxy");
        sv.activeSection = "general";
        sv.searchText = I18n.t("settings.net.caFile");
        verify(sv._openFirstMatch());
        tryVerify(() => block(sv, "network").visible, 2000, "search did not find the company CA row");
        sv.searchText = "";
    }

    function test_invalid_fields_keep_their_drafts_and_lunch_saves_as_one_range() {
        const sv = make();
        sv.openSection("calendar");
        sv.setGroup("calendar", {lunchOn: true, lunchStart: "13:00", lunchEnd: "14:00"});
        const start = findChild(sv, "settings-lunch-start-field");
        const end = findChild(sv, "settings-lunch-end-field");
        start.forceActiveFocus(Qt.TabFocusReason);
        start.text = "15:30";
        end.forceActiveFocus(Qt.TabFocusReason);
        compare(start.text, "15:30");
        compare(sv.settings.calendar.lunchStart, "13:00");
        verify(findChild(sv, "settings-lunch-end").invalid);
        end.text = "16:00";
        keyClick(Qt.Key_Return);
        compare(sv.settings.calendar.lunchStart, "15:30");
        compare(sv.settings.calendar.lunchEnd, "16:00");
        end.text = "9:3";
        start.forceActiveFocus(Qt.TabFocusReason);
        compare(end.text, "9:3");
        compare(sv.settings.calendar.lunchEnd, "16:00");
        end.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Escape);
        compare(end.text, "16:00");

        sv.openSection("notifications");
        sv.setGroup("sound", {enabled: true, meetingChimes: true, meetingChimeMinutes: [15, 5]});
        const chimes = findChild(sv, "settings-sound-meeting-minutes");
        const field = findChild(sv, "settings-sound-meeting-minutes-field");
        field.text = "20, 200";
        chimes.commitPending();
        verify(chimes.invalid && chimes.status.length > 0);
        compare(chimes.currentText(), "20, 200");
        compare(JSON.stringify(sv.settings.sound.meetingChimeMinutes), "[15,5]");
        field.text = "5, 15";
        chimes.commitPending();
        compare(chimes.currentText(), "15, 5");
        sv.openSection("appearance");
        sv.set("notes", "textWidth", 700);
        findChild(sv, "settings-notes-text-width-field").text = "";
        findChild(sv, "settings-notes-text-width").commitPending();
        compare(sv.settings.notes.textWidth, undefined);
    }

    function test_quiet_hours_cancel_reverts_both_fields_and_enter_commits_both() {
        const sv = make();
        sv.openSection("notifications");
        sv.setGroup("notifications", {quietHours: true, quietFrom: "19:00", quietTo: "09:00"});
        const trigger = findChild(sv, "settings-quiet-hours-value");
        const popup = findChild(sv, "settings-quiet-popup");
        trigger.picked("on");
        tryCompare(popup, "opened", true);
        const start = findChild(popup.contentItem, "settings-quiet-from");
        const end = findChild(popup.contentItem, "settings-quiet-to");
        tryVerify(() => start.activeFocus);
        start.text = "9:00";
        end.forceActiveFocus(Qt.TabFocusReason);
        verify(!popup.valid);
        end.text = "8:00";
        keyClick(Qt.Key_Escape);
        tryCompare(popup, "visible", false);
        compare(sv.settings.notifications.quietFrom, "19:00");
        compare(sv.settings.notifications.quietTo, "09:00");
        trigger.picked("on");
        tryCompare(popup, "opened", true);
        compare(start.text, "19:00");
        compare(end.text, "09:00");
        start.text = "21:30";
        end.text = "8:00";
        end.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryCompare(popup, "visible", false);
        compare(sv.settings.notifications.quietFrom, "21:30");
        compare(sv.settings.notifications.quietTo, "08:00");
    }

    function test_network_confirmation_belongs_to_the_certificate_being_reviewed() {
        const sv = make();
        sv.openSection("network");
        const net = findChild(sv, "settings-network-root");
        verify(net && net.visible);
        compare(net.localCertificatePath("file:///C:/A%20B%23%25.pem"), "C:/A B#%.pem");
        compare(net.localCertificatePath("file:///tmp/Cert%20Name.pem"), "/tmp/Cert Name.pem");
        compare(net.localCertificatePath("file://server/path"), "//server/path");
        compare(net.localCertificatePath("https://example.invalid/cert.pem"), "");
        compare(net.localCertificatePath("file:///tmp/%XY"), "");

        const before = AppController.appSettingsJson;
        const digest = Array(16).fill("FA:CE").join(":");
        const seen = { host: "corp.invalid", sha256: "synthetic-a", fingerprint: digest,
                       errors: ["Untrusted"], issuer: "Synthetic CA" };
        net.untrusted = [seen];
        const row = findChild(net, "settings-net-untrusted-corp.invalid");
        verify(row && row.visible && row.status.includes(seen.fingerprint));
        row.triggered("trust");
        const dialog = findChild(net, "settings-net-confirm");
        tryCompare(dialog, "opened", true);
        verify(dialog.current && dialog.fact.includes(seen.issuer) && dialog.fact.includes(seen.fingerprint));
        verify(dialog.width >= Math.min(dialog.digestWidth.advanceWidth, sv.Window.window.width - 2 * Theme.spSm));
        tryVerify(() => findChild(dialog.contentItem, "settings-net-cancel").activeFocus);
        net.untrusted = [Object.assign({}, seen, { sha256: "synthetic-b", fingerprint: "FA:AD" })];
        tryCompare(dialog, "visible", false);
        verify(!dialog.current);
        compare(AppController.appSettingsJson, before);

        // Only populate the page's view model. Exercise cancellation without
        // reading a real secret or sending the confirmation to the controller.
        net.status = Object.assign({}, net.status, { hasProxyPassword: true });
        const forget = findChild(net, "settings-net-forget-proxy");
        verify(forget && forget.visible);
        forget.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryCompare(dialog, "opened", true);
        compare(dialog.passwordKey, "proxyPassword");
        verify(!dialog.cert);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        compare(AppController.appSettingsJson, before);
    }

    function test_nav_switches_the_page_from_its_top() {
        const sv = make();
        const fl = scroller(sv);
        sv.activeSection = "appearance";
        tryVerify(() => fl.contentHeight > fl.height, 3000, "Внешний вид fits one screen: nothing to scroll");
        fl.contentY = 200;
        mouseClick(findChild(sv, "settings-nav-calendar"));
        compare(sv.activeSection, "calendar");
        compare(visibleBlocks(sv).join(","), "calendar");
        compare(fl.contentY, 0, "a new page opened scrolled down");
        // Help and About under the list switch it too.
        mouseClick(findChild(sv, "settings-nav-about-click"));
        compare(sv.activeSection, "about");
        compare(visibleBlocks(sv).join(","), "about");
    }

    // ↑/↓ in the list switch the page, Enter or → goes into it, Esc comes
    // back to the list; "/" and Ctrl+F go to the search.
    function test_keys_walk_the_list_into_a_page_and_back() {
        const sv = make();
        const search = findChild(sv, "settings-search");
        search.forceActiveFocus();
        keyClick(Qt.Key_Down);
        verify(findChild(sv, "settings-nav-general").activeFocus, "↓ from the search did not reach the list");
        keyClick(Qt.Key_Down);
        compare(sv.activeSection, "appearance");
        const page = block(sv, "appearance");
        keyClick(Qt.Key_Right);
        verify(isInside(sv.Window.activeFocusItem, page), "→ did not go into the page");
        keyClick(Qt.Key_Escape);
        verify(findChild(sv, "settings-nav-appearance").activeFocus, "Esc did not come back to the list");
        keyClick(Qt.Key_Return);
        verify(isInside(sv.Window.activeFocusItem, page), "Enter did not go into the page");
        keyClick("/");
        verify(search.activeFocus, "/ in a page did not reach the search");
        compare(search.text, "");
        findChild(sv, "settings-nav-appearance").forceActiveFocus();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        verify(search.activeFocus, "Ctrl+F did not reach the search");
        // The page of About, under the list, the same way.
        sv.activeSection = "about";
        findChild(sv, "settings-nav-about-click").forceActiveFocus();
        keyClick(Qt.Key_Return);
        verify(isInside(sv.Window.activeFocusItem, block(sv, "about")), "Enter on About did not go into its page");
        keyClick(Qt.Key_Escape);
        verify(findChild(sv, "settings-nav-about-click").activeFocus, "Esc did not come back to About");
    }

    // Search has its own page. Enter lands on the row and opens its fold.
    function test_search_jumps_to_the_page_and_opens_its_fold() {
        const sv = make();
        compare(sv.activeSection, "general");
        const text = I18n.t("settings.notif.snoozeShort");
        const search = findChild(sv, "settings-search");
        search.forceActiveFocus();
        sv.searchText = text;
        compare(sv.activeSection, "general");
        compare(visibleBlocks(sv).length, 0);
        keyClick(Qt.Key_Return);
        tryCompare(sv, "activeSection", "notifications");
        compare(visibleBlocks(sv).join(","), "notifications");
        const row = findChild(sv, "settings-snooze-short");
        tryVerify(() => row.visible, 2000, "the row in the fold is not on screen");
        tryVerify(() => isInside(sv.Window.activeFocusItem, row), 4000, "focus is not on the setting");
        keyClick(Qt.Key_Escape);
        verify(sv.showResults);
        compare(sv.searchText, text);
        compare(visibleBlocks(sv).length, 0);
        sv.searchText = "";
        verify(row.visible, "the fold closed under the setting just found");
        compare(visibleBlocks(sv).join(","), "notifications");
        // The fold says what is inside and how much.
        const head = findChild(block(sv, "notifications"), "settings-more-text");
        verify(head.text.indexOf(I18n.t("settings.more.sum.notifications")) === 0, head.text);
    }

    // The label column broke "Все клавиши", "С чего начать", "Рабочие часы"
    // word by word after the "?" came (dogfood 2026-10-21): a short label
    // keeps its one line, and the "?" sits right after its words.
    function checkLabels(sv, section, names) {
        sv.activeSection = section;
        for (let i = 0; i < names.length; i++) {
            const row = findChild(sv, names[i]);
            verify(row !== null, names[i]);
            if (!row.visible) continue;
            const label = findChild(row, "settings-row-label");
            tryVerify(() => row.width > 0 && label.width > 0, 2000, names[i] + " not laid out");
            // Once the page has settled (a page just switched lays out over
            // a frame or two).
            tryCompare(label, "lineCount", 1, 2000, names[i] + " «" + row.label + "» wraps at " + Theme.scale);
            verify(label.width >= label.implicitWidth - 1, names[i] + " is squeezed: " + label.width + " < " + label.implicitWidth);
            const tip = findChild(row, "settings-tip-button");
            if (tip) {
                const gap = tip.mapToItem(row, 0, 0).x - (label.mapToItem(row, 0, 0).x + label.width);
                verify(gap >= 0 && gap <= Theme.spSm + 2, names[i] + ": the ? is " + gap + "px from its label");
            }
        }
    }
    function setScale(s) {
        const o = JSON.parse(tc._saved || "{}");
        o.appearance = Object.assign({}, o.appearance || {}, { uiScale: s });
        AppController.appSettingsJson = JSON.stringify(o);
        compare(Theme.scale, s);
    }
    function test_short_labels_keep_one_line_data() {
        return [ { tag: "100%", scale: 1.0 }, { tag: "150%", scale: 1.5 } ];
    }
    function test_short_labels_keep_one_line(data) {
        setScale(data.scale);
        const sv = make();
        checkLabels(sv, "help", ["settings-help-keys", "settings-help-start", "settings-help-hints-mode", "settings-help-hints",
                                 "settings-help-hints-list", "settings-report-issue"]);
        checkLabels(sv, "about", ["settings-whats-new", "settings-feature-build", "settings-updates"]);
        checkLabels(sv, "calendar", ["settings-work-hours", "settings-workdays", "settings-lunch", "settings-week-start"]);
        checkLabels(sv, "general", ["settings-general-work-hours", "settings-general-lunch"]);
        checkLabels(sv, "notifications", ["settings-notif-meetings", "settings-ci-failed", "settings-quiet-hours"]);
    }

    // The guide's reader is a modal layer: opened with the mouse, the keys
    // typed are the reader's, never the page's or the app's behind it (a
    // typed "t" said "t теперь — таймер", dogfood 2026-10-21).
    function test_help_reader_holds_the_keyboard() {
        const sv = make();
        sv.activeSection = "help";
        // The keyboard sits on the page, as after any click on it.
        findChild(sv, "settings-nav-help-click").forceActiveFocus();
        host.leaked = 0;
        const open = findChild(sv, "settings-help-start-open-click");
        verify(open !== null);
        mouseClick(open);
        const reader = findChild(sv, "settings-help-reader");
        tryCompare(reader, "opened", true);
        tryVerify(() => isInside(sv.Window.activeFocusItem, reader.contentItem), 2000, "the guide did not take the keyboard");
        keyClick(Qt.Key_T);
        keyClick(Qt.Key_G);
        keyClick(Qt.Key_B);
        compare(host.leaked, 0, "keys went past the reader");
        verify(reader.visible);
        keyClick(Qt.Key_Escape);
        tryCompare(reader, "visible", false);
    }

    function test_search_finds_a_setting_inside_a_section() {
        const sv = make();
        sv.searchText = I18n.t("settings.appearance.accent");
        verify(sv.searchMatches.some((m) => m.key === "settings.appearance.accent"));
        verify(sv.showResults && sv._openFirstMatch());
        tryVerify(() => block(sv, "appearance").visible, 2000, "opening a result did not show its page");
        verify(!findChild(sv, "settings-nav-git").visible, "a section without a hit stays in the list");
        sv.searchText = "zzqxv-nothing";
        verify(sv.searchEmpty);
        sv.searchText = "";
        verify(findChild(sv, "settings-nav-git").visible);
        verify(block(sv, "appearance").visible, "clearing the search moved the page");
    }

    // A5-26: the UI says "резервная копия" now, but "бэкап" (the word people
    // type) still finds the backups rows in Data, in either language.
    function test_search_finds_backups_by_the_old_word() {
        const sv = make();
        sv.searchText = "бэкап";
        verify(sv.searchMatches.some((m) => m.key === "settings.data.backups"), "бэкап finds nothing");
        verify(sv._openFirstMatch());
        tryVerify(() => block(sv, "data").visible, 2000, "the backup result did not show its page");
        verify(!sv.searchEmpty);
        sv.searchText = "";
    }

    function test_grouped_search_has_no_limit_or_duplicate_settings() {
        const sv = make();
        sv.searchText = "e";  // English titles and hints in either UI language.
        const list = findChild(sv, "settings-result-list");
        verify(list.visible && sv.searchMatches.length > 25);
        tryCompare(list, "count", sv.searchMatches.length);
        const keys = {};
        const groups = {};
        let last = "";
        for (const hit of sv.resultRows) {
            const key = hit.key || hit.id;
            verify(!keys[key], "duplicate control " + key);
            keys[key] = true;
            if (last !== hit.section) {
                verify(!groups[hit.section], "split group " + hit.section);
                last = hit.section;
            }
            groups[last] = (groups[last] || 0) + 1;
        }
        for (const section in groups) compare(sv.searchCounts[section], groups[section]);
        verify(groups.appearance > 1);
        waitForRendering(list);
        mouseClick(findChild(sv, "settings-nav-appearance"));
        compare(sv.resultScope, "appearance");
        tryCompare(list, "count", groups.appearance);
        verify(sv.resultRows.every(hit => hit.section === "appearance"));
        list.currentIndex = 1;
        tryVerify(() => list.currentItem && list.currentItem.index === 1);
        waitForRendering(list);
        const row = list.currentItem;
        mouseClick(row, row.width / 2, row.height / 2);
        tryVerify(() => sv.searchDetail && block(sv, "appearance").visible);
        verify(!list.visible);
        const back = findChild(sv, "settings-back-to-results");
        verify(back.visible);
        mouseClick(back);
        verify(list.visible && !back.visible);
        compare(sv.searchText, "e");
        compare(sv.resultScope, "appearance");
        compare(list.currentIndex, 1);
        mouseClick(findChild(sv, "settings-nav-all"));
        tryCompare(list, "count", sv.searchMatches.length);
        sv.searchText = I18n.t("settings.cal.workHours");
        compare(sv.resultRows.filter(hit => hit.key === "settings.cal.workHours").length, 1);
    }

    function test_old_tweaks_values_read_the_same() {
        AppController.appSettingsJson = JSON.stringify({ appearance: { reducedMotion: true, cursorColor: "#d97706" } });
        AppController.theme = "light";
        AppController.density = "compact";
        const sv = make();
        sv.openSection("appearance");
        compare(findChild(sv, "settings-theme").value, "light");
        compare(findChild(sv, "settings-density").value, "compact");
        compare(findChild(sv, "settings-motion").value, "min");
        // A swatch picked before is kept: the accent reads "custom", the
        // swatch row still shows it.
        compare(Theme.accentTone, "custom");
        compare(findChild(sv, "settings-cursor-color").value, "#d97706");
    }

    function test_theme_accent_density_motion_apply_at_once() {
        const sv = make();
        sv.openSection("appearance");
        findChild(sv, "settings-theme").selected("system");
        compare(AppController.theme, "system");
        verify(Theme.slot === "dark" || Theme.slot === "light");
        findChild(sv, "settings-accent").selected("ink");
        compare(Theme.accentTone, "ink");
        verify(Theme.cursorColorPick.length > 0);
        findChild(sv, "settings-accent").selected("theme");
        compare(Theme.accentTone, "theme");
        compare(Theme.cursorColorPick, String(Theme.accent));
        findChild(sv, "settings-density").selected("spacious");
        compare(AppController.density, "spacious");
        verify(Theme.spacious);
        findChild(sv, "settings-motion").selected("min");
        verify(Theme.reducedMotion);
        findChild(sv, "settings-motion").selected("full");
        verify(!Theme.reducedMotion);
    }

    function test_style_switch_and_custom() {
        const sv = make();
        sv.activeSection = "appearance";
        findChild(sv, "settings-style").picked("quiet");
        compare(Style.name, "quiet");
        findChild(sv, "settings-style").picked("bold");
        compare(Style.name, "bold");
        const reset = findChild(sv, "settings-style-reset");
        verify(!reset.visible);
        findChild(sv, "settings-style-counters").toggled(false);
        compare(Style.name, "custom");
        verify(reset.visible, "no way back from Custom");
        // Тихий / Насыщенный / Свой, always (DG-098); Свой only says so.
        compare(findChild(sv, "settings-style").options.length, 3);
        findChild(sv, "settings-style").picked("custom");
        compare(Style.name, "custom");
        reset.activated();
        compare(Style.name, "bold");
    }

    // Справка → Подсказки (dogfood 2026-10-22, Hints.dc.html): "Порциями ·
    // Все сразу · Не показывать", "прочитано X из Y" with "Сбросить", and
    // every hint as a list — its text, and its place when it has a view.
    function test_hints_mode_counter_and_the_list() {
        const was = AppController.hintsMode;
        const sv = make();
        sv.activeSection = "help";
        const mode = findChild(sv, "settings-help-hints-mode");
        verify(mode !== null);
        findChild(sv, "settings-help-hints-mode-all-click").activated();
        compare(AppController.hintsMode, "all");
        compare(mode.status, I18n.t("settings.help.hintsMode.allHint"));
        findChild(sv, "settings-help-hints-mode-off-click").activated();
        compare(AppController.hintsMode, "off");
        compare(mode.status, I18n.t("settings.help.hintsMode.offHint"));
        verify(findChild(sv, "settings-help-hints-mode-off").sel, "the picked one is marked");
        findChild(sv, "settings-help-hints-mode-batch-click").activated();
        compare(AppController.hintsMode, "batch");

        const reset = findChild(sv, "settings-help-hints");
        compare(reset.status, I18n.t("settings.help.hintsRead").arg(AppController.coachMarksRead).arg(AppController.coachMarkCount));

        findChild(sv, "settings-help-hints-list-open-click").activated();
        const list = findChild(sv, "hints-list");
        verify(list !== null);
        tryVerify(() => list.opened, 1000, "the list did not open");
        compare(list.items.length, AppController.coachMarkCount, "every hint is listed");
        const titles = list.items.map(m => m.title);
        verify(titles.indexOf(I18n.t("coach.waits.title1")) >= 0, "the sidebar's hint is listed");
        verify(titles.every(t => t.length > 0 && t.indexOf("coach.") !== 0), "a title is missing: " + titles.join(" | "));
        verify(list.items.every(m => m.body.length > 0 && m.body.indexOf("coach.") !== 0), "a text is missing");
        const lv = findChild(list.contentItem, "hints-list-view");
        verify(lv !== null);
        tryVerify(() => lv.currentItem !== null && findChild(lv.currentItem, "hints-list-open").activeFocus);
        keyClick(Qt.Key_End);
        tryCompare(lv, "currentIndex", lv.count - 1);
        tryVerify(() => findChild(lv.currentItem, "hints-list-open").activeFocus);
        keyClick(Qt.Key_Home);
        tryCompare(lv, "currentIndex", 0);
        const waitsIdx = list.items.findIndex(m => m.id === "waitsIntro");
        verify(waitsIdx >= 0);
        wait(50);  // let HintsListPopup's onOpened Qt.callLater(_focusFirst) settle at row 0 first
        lv.positionViewAtIndex(waitsIdx, ListView.Center);
        tryVerify(() => findChild(list.contentItem, "hints-list-row-waitsIntro") !== null, 1000);
        findChild(findChild(list.contentItem, "hints-list-row-waitsIntro"), "hints-list-open").activated();
        compare(list.openId, "waitsIntro");
        compare(findChild(list.contentItem, "hints-list-title").text, I18n.t("coach.waits.title1"));
        verify(findChild(list.contentItem, "hints-list-body").text.indexOf(I18n.t("coach.waits.body1")) === 0);
        verify(findChild(list.contentItem, "hints-list-go").visible);
        compare(list.current.hintCommand, "people.open");
        verify(findChild(list.contentItem, "hints-list-go").text.includes(I18n.t("tools.people.title")));
        findChild(list.contentItem, "hints-list-back").clicked();
        compare(list.openId, "");
        const filter = findChild(list.contentItem, "hints-list-filter");
        filter.forceActiveFocus(Qt.TabFocusReason);
        const searchHeight = list.height;
        filter.text = "zzzzzz-no-coach";
        tryCompare(lv, "count", 0);
        compare(list.height, searchHeight);
        keyClick(Qt.Key_Return);
        verify(!list.openId && filter.activeFocus);
        filter.text = I18n.t("coach.waits.title1");
        tryVerify(() => lv.count > 0);
        keyClick(Qt.Key_Return);
        tryCompare(list, "openId", "waitsIntro");
        tryCompare(findChild(list.contentItem, "hints-list-back"), "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(list, "openId", "");
        compare(filter.text, I18n.t("coach.waits.title1"));
        tryVerify(() => lv.currentItem !== null && findChild(lv.currentItem, "hints-list-open").activeFocus);
        keyClick(Qt.Key_Escape);
        tryVerify(() => filter.text === "" && filter.activeFocus && list.opened);
        list.show("ciRed");
        verify(findChild(list.contentItem, "hints-list-go").visible, "the board is a place to go");
        const actions = [];
        sv.actionRequested.connect((id) => actions.push(id));
        list.show("weekRecap");
        findChild(list.contentItem, "hints-list-go").clicked();
        tryVerify(() => !list.visible, 1000);
        tryVerify(() => actions.length === 1);
        compare(actions[0], "recap.open");
        AppController.hintsMode = was;
    }
}
