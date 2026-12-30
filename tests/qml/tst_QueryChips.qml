// The query under the Tasks header (APP-261): finished clauses become chips,
// the rest stays in the field; × and Backspace take a condition back; a query
// set from outside (a saved view) is split again.
import QtQuick
import QtTest
import QtQuick.Controls as QQC
import TodoCpp

TestCase {
    id: tc
    name: "QueryChips"
    visible: true
    when: windowShown
    width: 1000
    height: 520

    property var bar: null

    function typeText(t) { for (let i = 0; i < t.length; i++) keyClick(t[i]); }

    function init() {
        tc.bar = createTemporaryQmlObject('import TodoCpp; TopBar { width: 1000; section: "tasks"; view: "board" }', tc);
        verify(tc.bar !== null);
    }

    function test_local_column_open_set_tracker_status_and_plan_are_distinct() {
        for (const language of ["en", "ru"]) {
            const previous = AppController.language;
            try {
                AppController.language = language;
                const column = tc.bar._chip("status:todo");
                const tracker = tc.bar._chip('remote:"On Hold"');
                const open = tc.bar._chip("is:open");
                compare(column.key, I18n.t("query.key.status"));
                compare(tracker.key, I18n.t("query.key.remote"));
                compare(tracker.value, "On Hold");
                compare(open.value, I18n.t("query.is.open"));
                verify(open.key !== column.key && open.key !== tracker.key && tracker.key !== column.key);
                compare(tc.bar._chip("колонка:todo").key, column.key);
                compare(tc.bar._chip("план:overdue").value, I18n.t("query.pastPlan"));
                verify(tc.bar._chip("scheduled:overdue").value !== tc.bar._chip("due:overdue").value);
                compare(tc.bar._chip("is:closed").value, tc.bar._chip("is:done").value);
                compare(tc.bar._chip("has:due").value, tc.bar._chip("has:deadline").value);
                for (const value of ["unscheduled", "someday", "recurring"])
                    compare(tc.bar._chip("is:" + value).value, I18n.t("query.is." + value));
                verify(tc.bar._chip("has:notes,draft").value.includes(I18n.t("query.or").toLowerCase()));
            } finally { AppController.language = previous; }
        }
    }

    function test_lenses_follow_shortcut_changes() {
        compare(tc.bar.lenses[0].keys, AppController.shortcutText("view.board"));
        compare(tc.bar.lenses[1].keys, AppController.shortcutText("view.timeline"));
        const previous = AppController.shortcutFor("view.board");
        try {
            verify(AppController.setShortcut("view.board", ""));
            tryVerify(() => tc.bar.lenses[0].keys === AppController.shortcutText("view.board"));
        } finally {
            AppController.setShortcut("view.board", previous);
        }
    }

    function test_oversized_profile_and_long_expression_stay_inside_the_field() {
        const before = AppController.appSettingsJson;
        try {
            const cfg = JSON.parse(before || "{}");
            cfg.appearance = Object.assign({}, cfg.appearance || {}, {uiScale: 1.5});
            AppController.appSettingsJson = JSON.stringify(cfg);
            tc.bar.width = 420;
            tc.bar.profileName = "Payments · Длинное имя рабочего профиля с несколькими проектами";
            const query = 'status:"On Hold" OR is:blocked tag:fire';
            tc.bar.searchText = query;
            const profile = findChild(tc.bar, "query-chip-profile");
            const label = findChild(profile, "property-chip-value");
            const input = findChild(tc.bar, "topbar-search");
            const summary = findChild(tc.bar, "query-preview");
            // Text re-elides immediately but the parent Row positions on polish.
            tryVerify(() => profile.visible && label.truncated && label.width > 0
                && label.mapToItem(profile, 0, 0).x >= 0
                && label.mapToItem(profile, label.width, 0).x <= profile.width + 1);
            tryVerify(() => summary.visible && summary.truncated);
            const column = AppController.statuses.find(s => s.name.toLowerCase() === "on hold");
            verify(summary.text.includes(column ? column.name : "On Hold"), summary.text);
            verify(summary.text.includes(I18n.t("query.key.status")), summary.text);
            verify(summary.text.includes(I18n.t("query.or").toLowerCase()), summary.text);
            verify(summary.text.includes(I18n.t("query.is.blocked")), summary.text);
            verify(!summary.text.includes("status:"), summary.text);
            compare(input.QQC.ToolTip.text, query);
            input.forceActiveFocus(Qt.TabFocusReason);
            tryVerify(() => !summary.visible && input.autoScroll);
            compare(input.text, query);
        } finally {
            AppController.appSettingsJson = before;
        }
    }

    function test_narrow_calendar_keeps_period_and_zoom_inside_the_pane() {
        tc.bar.section = "calendar";
        tc.bar.view = "week";
        const title = findChild(tc.bar, "view-header-title");
        const nav = findChild(tc.bar, "calendar-nav");
        const zoom = findChild(tc.bar, "view-header-zoom");
        const within = item => item.visible && item.width > 0
            && item.mapToItem(tc.bar, 0, 0).x >= 0
            && item.mapToItem(tc.bar, item.width, 0).x <= tc.bar.width;
        tc.bar.width = 450;
        tryVerify(() => within(title) && within(nav) && within(zoom)
            && zoom.mapToItem(tc.bar, 0, 0).y >= title.mapToItem(tc.bar, 0, title.height).y);
        tc.bar.width = 1000;
        tryVerify(() => within(title) && within(nav) && within(zoom)
            && zoom.mapToItem(tc.bar, 0, 0).y < title.mapToItem(tc.bar, 0, title.height).y);
    }

    function test_a_query_from_outside_is_split_into_chips() {
        tc.bar.searchText = "status:blocked fix login priority:P0";
        compare(tc.bar.conditions.length, 2);
        compare(tc.bar.conditions[0].raw, "status:blocked");
        compare(tc.bar.conditions[1].raw, "priority:P0");
        compare(tc.bar.conditions[1].value, "P0");
    }

    function test_a_group_of_named_cards_keeps_exact_ids_in_one_editable_chip() {
        const ids = "id:APP-3,APP-13,team%2F54,ABC-77";
        tc.bar.searchText = ids;
        compare(tc.bar.conditions.length, 1);
        compare(tc.bar.conditions[0].value, "APP-3, APP-13, team/54  +1");
        compare(tc.bar.conditions[0].raw, ids);
        compare(tc.bar.conditions[0].bad, false);
        tc.bar.removeCondition(0);
        compare(tc.bar.searchText, "");
    }

    function test_removing_a_chip_keeps_the_rest() {
        tc.bar.searchText = "due:week fix tag:ui";
        tc.bar.removeCondition(0);
        compare(tc.bar.searchText, "tag:ui fix");
        compare(tc.bar.conditions.length, 1);
    }

    function test_a_typed_clause_moves_into_a_chip() {
        tc.bar.focusSearch();
        typeText("is:blocked ");
        tryCompare(tc.bar, "searchText", "is:blocked");
        compare(tc.bar.conditions.length, 1);
        typeText("api");
        tryCompare(tc.bar, "searchText", "is:blocked api");
    }

    function test_backspace_on_an_empty_field_takes_the_last_chip() {
        tc.bar.searchText = "is:blocked due:today";
        tc.bar.focusEnd();
        keyClick(Qt.Key_Backspace);
        compare(tc.bar.searchText, "is:blocked");
    }

    function test_an_or_query_stays_as_typed() {
        tc.bar.searchText = "status:todo OR status:blocked";
        compare(tc.bar.conditions.length, 0);
    }

    function test_tab_navigates_without_inventing_a_search() {
        for (const q of ["", "is:open", 'remote:"On Hold"']) {
            tc.bar.searchText = q;
            tc.bar.focusEnd();
            const field = findChild(tc.bar, "topbar-search");
            const offers = findChild(tc.bar, "task-query-offers");
            tryCompare(offers, "opened", true);
            compare(tc.bar.chosen, -1);
            keyClick(Qt.Key_Tab);
            tryCompare(field, "activeFocus", false);
            compare(tc.bar.searchText, q);
            compare(field.text, "");
        }
    }

    function test_laptop_toolbar_names_the_profile_once_and_keeps_actions_in_reach() {
        const previous = Style.name;
        Style.apply("bold");
        try {
            tc.bar.width = Theme.px(1240);
            tc.bar.profileName = "Payments";
            tc.bar.profileInSidebar = true;
            tc.bar.searchText = "is:open";
            const query = findChild(tc.bar, "view-header-query");
            const lenses = findChild(tc.bar, "view-header-lenses");
            const profile = findChild(tc.bar, "query-chip-profile");
            const save = findChild(tc.bar, "query-save-view");
            const field = findChild(tc.bar, "topbar-search");
            tryVerify(() => field.width >= Theme.px(144) && query.height > 0 && lenses.height > 0);
            const queryCenter = query.mapToItem(tc.bar, 0, query.height / 2);
            const lensesCenter = lenses.mapToItem(tc.bar, 0, lenses.height / 2);
            verify(Math.abs(queryCenter.y - lensesCenter.y) < 2);
            verify(save.visible && save.width > 0 && !profile.visible);
            tc.bar.profileInSidebar = false;
            tryVerify(() => profile.visible && field.width > 0);
            tc.bar.view = "list";
            verify(!profile.visible);
        } finally {
            Style.apply(previous);
        }
    }

    function test_roomy_search_gets_a_row_and_survives_split_screen() {
        const previous = Style.name;
        Style.apply("bold");
        try {
            const bar = tc.bar;
            bar.width = Theme.px(1490);
            bar.viewportHeight = Theme.px(945);
            bar.searchText = 'is:open remote:"On Hold"';
            const query = findChild(bar, "view-header-query");
            const lenses = findChild(bar, "view-header-lenses");
            const center = item => item.mapToItem(bar, 0, item.height / 2).y;
            tryVerify(() => center(query) > center(lenses) + lenses.height / 2);
            const full = query.width;
            bar.viewportHeight = Theme.px(780);
            tryVerify(() => Math.abs(center(query) - center(lenses)) < 2 && query.width < full);
            compare(bar.searchText, 'is:open remote:"On Hold"');
            bar.width = Theme.px(590);
            tryVerify(() => center(query) > center(lenses) + lenses.height / 2);
            compare(bar.searchText, 'is:open remote:"On Hold"');
        } finally {
            Style.apply(previous);
        }
    }

    function test_bare_status_suggestions_keep_other_words_but_replace_every_status_word() {
        for (const before of ["", "retry "]) {
            tc.bar.clearQuery();
            tc.bar.focusEnd();
            tc.bar.catalog = { remote: ["On Hold", "In Code Review"] };
            typeText(before + "on ho");
            const hit = tc.bar.proposals.findIndex(p => p.insert === 'remote:"On Hold" ');
            verify(hit >= 0);
            tc.bar.useOffer(hit);
            compare(tc.bar.conditions.length, 1);
            compare(tc.bar.conditions[0].raw, 'remote:"On Hold"');
            compare(findChild(tc.bar, "topbar-search").text.trim(), before.trim());
        }
        tc.bar.clearQuery();
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["In Code Review"] };
        typeText("in code re");
        keyClick(Qt.Key_Tab);
        compare(tc.bar.searchText.trim(), 'remote:"In Code Review"');
    }

    function test_open_chip_scopes_the_whole_alternative_and_explicit_queries_keep_their_logic() {
        const a = 'remote:"On Hold"', b = 'remote:"In Review"';
        tc.bar.searchText = "is:open " + a;
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["On Hold", "In Review"] };
        const either = tc.bar.proposals.findIndex(p => p.insert === "OR ");
        verify(either >= 0);
        tc.bar.useOffer(either);
        typeText("remote:rev");
        keyClick(Qt.Key_Tab);
        keyClick(Qt.Key_Return);
        compare(tc.bar.searchText.trim(), "is:open (" + a + " OR " + b + ")");
        compare(tc.bar.conditions.length, 1);
        compare(tc.bar.conditions[0].raw, "is:open");
        tc.bar.removeCondition(0);
        compare(tc.bar.searchText.trim(), a + " OR " + b);
        const explicit = "is:open " + a + " OR " + b;
        tc.bar.searchText = explicit;
        tc.bar.commitTyped();
        compare(tc.bar.searchText, explicit);
    }

    function test_multiword_tracker_status_and_or_by_keyboard() {
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["On Hold", "In Review"] };
        typeText("status:on h");
        const popup = findChild(tc.bar, "task-query-offers");
        tryCompare(popup, "opened", true);
        const index = tc.bar.proposals.findIndex(p => p.insert === 'remote:"On Hold" ');
        verify(index >= 0);
        for (let i = 0; i <= index; ++i) keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(tc.bar.searchText, 'remote:"On Hold"');
        compare(tc.bar.conditions.length, 1);
        compare(tc.bar.conditions[0].value, "On Hold");
        tryCompare(popup, "opened", true);
        compare(tc.bar.proposals[0].insert, "OR ");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Tab);
        typeText("remote:rev");
        keyClick(Qt.Key_Tab);
        compare(tc.bar.searchText.trim(), 'remote:"On Hold" OR remote:"In Review"');
        compare(tc.bar.conditions.length, 0);
        compare(tc.bar.searchProblems.length, 0);
    }

    function test_jira_equality_prefers_the_tracker_even_when_a_local_column_matches() {
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["On Hold", "In Review"] };
        const field = findChild(tc.bar, "topbar-search");
        field.text = 'status = "On Hold" OR status="In Review"';
        compare(tc.bar.searchText, 'remote:"On Hold" OR remote:"In Review"');
        field.text = '"status = Open"';
        compare(tc.bar.searchText, '"status = Open"');
        field.text = "";
        typeText("status = on");
        verify(tc.bar.proposals.some(p => p.insert === 'remote:"On Hold" '));
        keyClick(Qt.Key_Tab);
        compare(tc.bar.searchText.trim(), 'remote:"On Hold"');
    }

    function test_a_space_inside_a_known_tracker_status_is_not_a_chip_boundary() {
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["In", "In Review"] };
        for (const prefix of ["status = ", "remote:", "-remote:"]) {
            tc.bar.clearQuery();
            tc.bar.focusEnd();
            typeText(prefix + "in ");
            compare(tc.bar.conditions.length, 0, prefix);
            typeText("review due:today");
            const neg = prefix.startsWith("-") ? "-" : "";
            compare(tc.bar.searchText, neg + 'remote:"In Review" due:today', prefix);
            compare(tc.bar.conditions.length, 1);
            compare(tc.bar.conditions[0].value, "In Review");
        }
    }

    function test_typed_status_recognises_only_the_known_phrase() {
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["On Hold"] };
        typeText("status:on hold crash");
        compare(tc.bar.searchText, 'status:"On hold" crash');
        keyClick(Qt.Key_Return);
        compare(tc.bar.conditions.length, 1);
        compare(findChild(tc.bar, "topbar-search").text, "crash");
    }

    function test_alternative_status_from_chip_and_light_dismiss() {
        tc.bar.searchText = 'remote:"On Hold"';
        tc.bar.editCondition(0);
        tc.bar.catalog = { remote: ["In Review", "On Hold"] };
        const popup = findChild(tc.bar, "task-query-offers");
        tryCompare(popup, "opened", true);
        compare(tc.bar.proposals.length, 2);
        const first = findChild(popup.contentItem, "query-offer-0");
        verify(first);
        waitForRendering(first, 200);
        mouseClick(first);
        tryCompare(tc.bar, "searchText", 'remote:"In Review"');
        keyClick(Qt.Key_Escape);
        tryCompare(popup, "visible", false);
        compare(tc.bar.searchText, 'remote:"In Review"');
    }

    function test_offer_in_the_middle_preserves_later_terms() {
        tc.bar.searchText = "due:today OR stat login";
        tc.bar.focusEnd();
        const field = findChild(tc.bar, "topbar-search");
        field.cursorPosition = field.text.indexOf(" login");
        tc.bar.useOffer(0);
        compare(field.text, "due:today OR status: login");
    }

    function test_filter_menu_keyboard_preserves_text() {
        tc.bar.focusSearch();
        typeText("login");
        const button = findChild(tc.bar, "view-header-presets");
        const menu = findChild(button, "query-preset");
        tryVerify(() => button.visible && button.width > 0);
        waitForRendering(button, 200);
        mouseClick(button);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        tryCompare(tc.bar, "searchText", "login priority:p0,p1");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        compare(findChild(tc.bar, "topbar-search").text, "login");
    }

    function test_filter_groups_match_any_value_but_keep_the_other_conditions() {
        tc.bar.searchText = 'is:open "quote OR text"';
        tc.bar.editStatus("remote", "On Hold");
        compare(tc.bar.searchText, 'is:open "quote OR text" remote:"On Hold"');
        tc.bar.editStatus("remote", "In Review");
        compare(tc.bar.searchText, 'is:open "quote OR text" remote:"On Hold,In Review"');
        compare(tc.bar.filterCount, 1);
        compare(tc.bar.conditions[1].value, "On Hold " + I18n.t("query.or").toLowerCase() + " In Review");
        tc.bar.editStatus("status", "prog");
        compare(tc.bar.filterCount, 2);
        compare(tc.bar.searchText, 'is:open "quote OR text" remote:"On Hold,In Review" status:prog');
        tc.bar.editStatus("remote", "on hold");
        compare(tc.bar.searchText, 'is:open "quote OR text" remote:"In Review" status:prog');
        tc.bar.changePreset("", true);
        compare(tc.bar.searchText, 'is:open "quote OR text"');
        tc.bar.editStatus("remote", 'Waiting, Team "A"');
        compare(tc.bar.conditions[1].value, 'Waiting, Team "A"');
        compare(tc.bar.trackerSelection.values[0], 'Waiting, Team "A"');
    }

    function test_menu_never_flattens_or_negated_and_incomplete_queries() {
        for (const q of ['tag:api OR remote:"On Hold"', '-remote:"On Hold"', 'status = "On Hold"',
                         '(remote:Open OR remote:Closed) is:open', 'remote:"unterminated']) {
            tc.bar.searchText = q;
            tc.bar.editStatus("remote", "In Review");
            compare(tc.bar.searchText, q);
        }
    }

    function test_value_picker_keyboard_and_back_are_local_to_the_menu() {
        const button = findChild(tc.bar, "view-header-presets");
        const menu = findChild(button, "query-preset");
        tc.bar.searchText = "is:open";
        tryVerify(() => button.visible && button.width > 0);
        mouseClick(button);
        tryCompare(menu, "opened", true);
        for (let n = 0; n < tc.bar.presets.length; ++n) keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Right);
        tryCompare(menu, "group", "status");
        const list = findChild(menu.contentItem, "query-preset-values");
        tryCompare(list, "activeFocus", true);
        verify(list.count >= 2);
        keyClick(Qt.Key_Space);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        tryVerify(() => menu.selectedIds.length === 2);
        compare(tc.bar.conditions.length, 2);
        compare(tc.bar.conditions[0].raw, "is:open");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "group", "");
        verify(menu.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        compare(tc.bar.columnSelection.values.length, 2);
        tc.bar.editCondition(1);
        tryCompare(menu, "opened", true);
        compare(menu.group, "status");
        mouseClick(findChild(menu.contentItem, "query-preset-reset"));
        tryCompare(tc.bar, "searchText", "is:open");
        mouseClick(findChild(menu.contentItem, "query-preset-done"));
        tryCompare(menu, "visible", false);
    }

    function test_presets_compose_with_search_and_reset_only_the_quick_filters() {
        tc.bar.searchText = "is:open #api login";
        tc.bar.changePreset("overdue");
        compare(tc.bar.searchText, "is:open #api login due:overdue");
        tc.bar.changePreset("priority");
        compare(tc.bar.selectedPresets.length, 2);
        tc.bar.changePreset("overdue");
        compare(tc.bar.searchText, "is:open #api login priority:p0,p1");
        tc.bar.changePreset("");
        compare(tc.bar.searchText, "is:open #api login");
        compare(tc.bar.selectedPresets.length, 0);
    }

    function test_presets_apply_to_each_or_branch_and_preserve_quoted_words() {
        const query = 'tag:ui "red OR blue" OR tag:api';
        tc.bar.searchText = query;
        tc.bar.changePreset("blocked");
        compare(tc.bar.searchText, 'tag:ui "red OR blue" is:blocked OR tag:api is:blocked');
        tc.bar.changePreset("blocked");
        compare(tc.bar.searchText, query);
    }

    function test_typing_boolean_filters_keeps_spaces_and_order() {
        tc.bar.focusEnd();
        const field = findChild(tc.bar, "topbar-search");
        typeText("source:jira ");
        compare(tc.bar.conditions.length, 1);
        typeText("AND priority:p1 OR source:local priority:p0");
        const query = "source:jira AND priority:p1 OR source:local priority:p0";
        compare(tc.bar.searchText.trim(), query);
        compare(tc.bar.conditions.length, 0);
        tc.bar.commitTyped();
        compare(field.text, query);
        compare(tc.bar.searchProblems.length, 0);
    }

    function test_grouped_status_completion_and_filters_preserve_scope() {
        tc.bar.focusEnd();
        tc.bar.catalog = { remote: ["On Hold", "In Review"] };
        const field = findChild(tc.bar, "topbar-search");
        field.text = "source:jira (status On H OR p1) is:open";
        field.cursorPosition = field.text.indexOf(" OR");
        const entry = tc.bar.proposals.findIndex(p => p.insert === 'remote:"On Hold" ');
        verify(entry >= 0);
        tc.bar.useOffer(entry);
        const query = 'source:jira (remote:"On Hold" OR p1) is:open';
        compare(tc.bar.searchText, query);
        compare(tc.bar.searchProblems.length, 0);
        tc.bar.changePreset("blocked");
        compare(tc.bar.searchText, query + " is:blocked");
        tc.bar.changePreset("blocked");
        compare(tc.bar.searchText, query);
        field.text = "(status On Hold OR remote:In Review)";
        compare(tc.bar.searchText, '(remote:"On Hold" OR remote:"In Review")');
    }

    function test_invalid_priority_offers_real_corrections() {
        tc.bar.focusEnd();
        typeText("priority:px");
        compare(tc.bar.searchProblems.length, 1);
        const index = tc.bar.proposals.findIndex(p => p.correction && p.insert.toLowerCase() === "priority:p2 ");
        verify(index >= 0);
        tc.bar.useOffer(index);
        compare(tc.bar.searchProblems.length, 0);
        compare(tc.bar.searchText.toLowerCase(), "priority:p2");
    }

    function test_an_unknown_clause_is_marked_not_dropped() {
        tc.bar.searchText = "stauts:x";
        compare(tc.bar.conditions.length, 1);
        verify(tc.bar.conditions[0].bad);
    }

    function test_clear_resets_everything() {
        tc.bar.searchText = "is:blocked words";
        tc.bar.clearQuery();
        compare(tc.bar.searchText, "");
        compare(tc.bar.conditions.length, 0);
    }
}
