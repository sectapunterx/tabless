// The heap 2 sidebar (APP-258): the three places and Settings, "New task",
// My views with their counts, folding to icons, and the profile switcher.
// The sidebar is tested on its own here; navigation by keys runs against
// the real Main in tst_ShellLayout.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "Sidebar"
    when: windowShown
    visible: true
    width: 700
    height: 720

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""
    property string savedView: ""
    property var made: []
    function init() {
        tc.savedSettings = AppController.appSettingsJson;
        tc.savedView = AppController.currentView;
        tc.made = [];
    }
    function cleanup() {
        for (const id of tc.made) AppController.deleteSavedView(id);
        AppController.clearPendingUndo();
        AppController.appSettingsJson = tc.savedSettings;
        AppController.currentView = tc.savedView;
    }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }
    function bar(expanded, h) {
        return make('import TodoCpp; Sidebar { height: ' + (h || 700) + '; expanded: ' + (expanded ? "true" : "false") + ' }');
    }
    function mkView(name, query) {
        const id = AppController.saveView(name, { query: query, priorities: [], sort: "manual",
                                                  archived: false, showDone: false, view: "board" });
        verify(id !== "");
        tc.made.push(id);
        return id;
    }
    function row(sb, i) {
        const list = findChild(sb, "sidebar-views-list");
        if (!list.visible) mouseClick(findChild(sb, "sidebar-views-head"));
        tryVerify(function () { return list.itemAtIndex(i) !== null; }, 1000, "no row " + i);
        return list.itemAtIndex(i);
    }
    function indexOfView(id) {
        return AppController.savedViews.findIndex(v => v.id === id);
    }

    // ── places ──

    function test_places_show_their_keys_as_keys() {
        AppController.appSettingsJson = "{}";
        Style.apply("bold");
        const sb = bar(true);
        tryCompare(sb, "width", sb.expandedWidth, 1000);
        for (const s of ["today", "tasks", "knowledge", "docs", "settings"]) {
            const r = findChild(sb, "sidebar-section-" + s);
            verify(r !== null, s);
            verify(findChild(r, "sidebar-label").visible);
        }
        // "Ctrl 1", written as keymap.md writes keys, not "Ctrl+1".
        if (Qt.platform.os !== "osx") {
            compare(sb.prettyKeys(AppController.shortcutFor("section.today")), "Ctrl 1");
            compare(sb.prettyKeys("Ctrl+,"), "Ctrl ,");
            compare(sb.prettyKeys("Ctrl+Shift+B"), "Ctrl Shift B");
        }
    }

    function test_rows_share_the_new_task_height_and_leave_a_gap() {
        const sb = bar(true);
        tryCompare(sb, "width", sb.expandedWidth, 1000);
        const today = findChild(sb, "sidebar-section-today");
        const tasks = findChild(sb, "sidebar-section-tasks");
        waitForRendering(sb);
        if (Theme.compact || Theme.spacious || Qt.platform.os === "osx") skip("the sheet is the default density");
        fuzzyCompare(tasks.y - today.y, Theme.px(38), 1, "row pitch");
        const add = findChild(sb, "sidebar-new-task");
        compare(add.height, today.height);
        const screens = findChild(sb, "sidebar-edit-screens");
        verify(screens.visible && findChild(sb, "sidebar-add-screen").visible);
        verify(screens.mapToItem(add, 0, 0).y >= add.height);
        // Screen editing stays by Settings. No secondary action between
        // creation and Today, and no collision with the first footer control.
        verify(screens.mapToItem(tasks, 0, 0).y >= tasks.height);
        const settings = findChild(sb, "sidebar-section-settings");
        verify(settings.mapToItem(screens, 0, 0).y >= screens.height);
    }

    function test_exactly_one_row_is_active() {
        const sb = bar(true);
        AppController.currentView = "month";
        const lit = () => ["today", "tasks", "knowledge", "calendar", "docs", "settings"].filter(s => findChild(sb, "sidebar-section-" + s).active);
        compare(lit(), ["calendar"], "month is the Calendar's (dogfood 2026-10-22)");
        AppController.currentView = "docs";
        compare(lit(), ["docs"]);
        AppController.currentView = "notes";
        compare(lit(), ["knowledge"], "the Notes row");
        // A saved view applied: it is lit, Tasks is not.
        const id = mkView("sb-probe", "sbprobe");
        sb.activeSavedViewId = id;
        AppController.currentView = "board";
        compare(lit(), []);
        verify(row(sb, indexOfView(id)).active);
        sb.activeSavedViewId = "";
        compare(lit(), ["tasks"]);
    }

    function fullyIn(item, viewport) {
        const y = item.mapToItem(viewport, 0, 0).y;
        return item.visible && item.height > 0 && y >= -0.5 && y + item.height <= viewport.height + 0.5;
    }

    function test_short_rail_tracks_custom_pages_and_keyboard_focus() {
        Workspace.enterEdit();
        try {
            const id = Workspace.addCustomPage("My work", "columns", "");
            const sb = bar(false, 420);
            const nav = findChild(sb, "sidebar-navigation");
            const custom = findChild(sb, "sidebar-custom-page-" + id);
            tryVerify(() => nav.interactive && custom.height > 0);
            sb.activeCustomPageId = id;
            tryVerify(() => fullyIn(custom, nav));
            sb.height = 350;
            tryVerify(() => fullyIn(custom, nav));
            sb.takeFocus();
            tryVerify(() => !!sb.Window.activeFocusItem && sb.Window.activeFocusItem.parent === custom);
            sb.activeCustomPageId = "";
            AppController.currentView = "today";
            const today = findChild(sb, "sidebar-section-today");
            tryVerify(() => fullyIn(today, nav));
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_shortcut_reveals_active_saved_view_in_both_scroll_areas() {
        AppController.appSettingsJson = JSON.stringify({sidebarViewsOpen: true});
        for (let i = 0; i < 15; ++i) mkView("Work " + i, "work" + i);
        const sb = bar(true, 490);
        const nav = findChild(sb, "sidebar-navigation");
        const list = findChild(sb, "sidebar-views-list");
        tryVerify(() => list.interactive && nav.interactive);
        AppController.currentView = "board";
        const last = list.count - 1;
        const chosenVisible = () => {
            const chosen = list.itemAtIndex(last);
            return chosen && chosen.active && fullyIn(chosen, list) && fullyIn(chosen, nav);
        };
        sb.activeSavedViewId = sb._savedViews[last].id;
        tryVerify(chosenVisible, 5000, "last saved view in both scroll areas");

        // The two creation buttons now stack, moving the saved views down
        // while the outer viewport and the active shortcut stay the same.
        const y = list.y;
        sb.widthSetting = 160;
        tryCompare(sb, "width", sb.expandedWidth);
        tryVerify(() => list.y > y);
        tryVerify(chosenVisible, 5000, "selection after the buttons wrap");

        // Manual scrolling should stick until the next shortcut.
        list.positionViewAtBeginning();
        waitForRendering(sb);
        tryCompare(list, "contentY", list.originY);
        sb.activeSavedViewId = sb._savedViews[0].id;
        tryVerify(() => {
            const first = list.itemAtIndex(0);
            return first && first.active && fullyIn(first, list) && fullyIn(first, nav);
        });
        sb.activeSavedViewId = sb._savedViews[last].id;
        tryVerify(chosenVisible, 5000, "another shortcut on the same screen");
        sb.takeFocus();
        tryVerify(() => list.itemAtIndex(last).activeFocus);
    }

    function test_a_click_opens_the_place_on_its_last_view() {
        const sb = bar(true);
        AppController.currentView = "list";
        AppController.currentView = "month";
        AppController.currentView = "notes";
        mouseClick(findChild(sb, "sidebar-section-tasks"));
        compare(AppController.currentView, "list");
        mouseClick(findChild(sb, "sidebar-section-calendar"));
        compare(AppController.currentView, "month", "the Calendar on the zoom it was left on");
        mouseClick(findChild(sb, "sidebar-section-today"));
        compare(AppController.currentView, "today");
        mouseClick(findChild(sb, "sidebar-section-knowledge"));
        compare(AppController.currentView, "notes");
        // Notes and Docs are a row each: each opens its own screen.
        mouseClick(findChild(sb, "sidebar-section-docs"));
        compare(AppController.currentView, "docs");
        mouseClick(findChild(sb, "sidebar-section-knowledge"));
        compare(AppController.currentView, "notes");
    }

    function test_new_task_asks_main() {
        const sb = bar(true);
        let n = 0;
        sb.newTaskRequested.connect(function () { n++; });
        mouseClick(findChild(sb, "sidebar-new-task"));
        compare(n, 1);
    }

    // ── folded ──

    function test_folded_keeps_an_icon_per_row_and_names_in_tooltips() {
        const sb = bar(false);
        tryCompare(sb, "width", sb.collapsedWidth, 1000);
        const r = findChild(sb, "sidebar-section-tasks");
        verify(!findChild(r, "sidebar-label").visible);
        verify(r.width >= 36, "the icon cell is cut to " + r.width);
        AppController.currentView = "today";
        mouseClick(r);
        compare(AppController.currentView, "board", "a folded row still works");
    }

    function test_the_wordmark_folds_the_sidebar() {
        const sb = bar(true);
        let n = 0;
        sb.toggleRequested.connect(function () { n++; });
        mouseClick(findChild(sb, "sidebar-collapse"));
        compare(n, 1);
    }

    // Folded, the mark on top opens it again: the wordmark that folds it is
    // hidden then, and a key was the only way back.
    function test_the_mark_opens_the_folded_sidebar() {
        const sb = bar(false);
        const mark = findChild(sb, "sidebar-expand");
        verify(mark.visible, "no way back to the sidebar");
        let n = 0;
        sb.toggleRequested.connect(function () { n++; });
        mouseClick(mark);
        compare(n, 1);
        verify(!findChild(bar(true), "sidebar-expand").visible);
    }

    // ── My views ──

    function test_counts_hide_zero_and_cap_at_999() {
        const sb = bar(true);
        compare(sb.countText(0), "");
        compare(sb.countText(undefined), "");
        compare(sb.countText(7), "7");
        compare(sb.countText(999), "999");
        compare(sb.countText(1000), "999+");
    }

    function test_the_quiet_style_shows_no_counts_and_no_keys() {
        AppController.appSettingsJson = "{}";
        // A new install has no tasks (APP-271): give the view one to count.
        if (AppController.tasks.rowCount() === 0)
            AppController.saveTask(AppController.quickTaskDraft("sidebar count", new Date()));
        const id = mkView("sb-all", "");
        const sb = bar(true);
        Style.apply("bold");
        const r = row(sb, indexOfView(id));
        tryVerify(() => r.countText.length > 0, 1000, "bold: a count");
        Style.apply("quiet");
        compare(r.countText, "");
        verify(!findChild(sb, "sidebar-key").visible);
        verify(findChild(sb, "sidebar-more").visible);
    }

    function test_a_long_name_elides_and_says_it_in_full() {
        const name = "A saved view whose name goes on and on and does not stop";
        const id = mkView(name, "sbprobe");
        const sb = bar(true);
        const r = row(sb, indexOfView(id));
        const t = findChild(r, "sidebar-view-name");
        tryVerify(() => t.truncated, 1000, "the name was not cut");
        verify(r.tooltipText.indexOf(name) === 0, r.tooltipText);
        verify(r.Accessible.name.indexOf(name) === 0, r.Accessible.name);
        verify(t.width + t.x <= sb.width, "the name ran past the sidebar");
    }

    function test_a_view_on_a_missing_column_lives_and_says_so() {
        const id = mkView("sb-gone", "status:nosuchcolumn");
        const sb = bar(true);
        const r = row(sb, indexOfView(id));
        compare(r.countText, "?");
        verify(r.tooltipText.indexOf("status:nosuchcolumn") >= 0, r.tooltipText);
    }

    function test_twenty_views_scroll_inside_the_block() {
        for (let i = 0; i < 22; i++) mkView("sb-many-" + i, "sbprobe");
        const sb = bar(true, 600);
        const list = findChild(sb, "sidebar-views-list");
        if (!list.visible) mouseClick(findChild(sb, "sidebar-views-head"));
        tryVerify(() => list.contentHeight > list.height, 1000, "the list fits after all");
        verify(list.interactive);
        compare(sb.height, 600, "the sidebar did not grow");
        const settings = findChild(sb, "sidebar-section-settings");
        verify(settings.mapToItem(sb, 0, 0).y + settings.height <= sb.height, "Settings was pushed off");
    }

    function test_reorder_from_the_keyboard_and_by_drag() {
        const a = mkView("sb-a", "sbprobe");
        const b = mkView("sb-b", "sbprobe");
        const c = mkView("sb-c", "sbprobe");
        const sb = bar(true);
        const ia = indexOfView(a);
        row(sb, ia).forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Down, Qt.ControlModifier);
        tryCompare(tc, "_bIndex", ia, 1000);
        compare(indexOfView(a), ia + 1);
        // Drag c two rows up, onto a's old place.
        const ic = indexOfView(c);
        const from = row(sb, ic);
        const to = row(sb, ic - 2);
        const p = to.mapToItem(from, to.width / 2, to.height / 2);
        mousePress(from, from.width / 2, from.height / 2);
        mouseMove(from, from.width / 2, from.height / 2 - Theme.spLg);
        mouseMove(from, p.x, p.y);
        mouseRelease(from, p.x, p.y);
        tryCompare(tc, "_cIndex", ic - 2, 1000);
        AppController.clearPendingUndo();
    }
    readonly property int _bIndex: AppController.savedViews.findIndex(v => v.name === "sb-b")
    readonly property int _cIndex: AppController.savedViews.findIndex(v => v.name === "sb-c")

    function test_saved_views_are_compact_until_opened_and_keep_the_selection() {
        AppController.appSettingsJson = "{}";
        const id = mkView("Urgent", "priority:P0");
        const sb = bar(true);
        const head = findChild(sb, "sidebar-views-head");
        const list = findChild(sb, "sidebar-views-list");
        verify(head.visible && !list.visible);
        AppController.currentView = "board";
        sb.activeSavedViewId = id;
        tryCompare(head, "label", "Urgent");
        verify(head.active);
        sb.savedViewModified = true;
        compare(head.label, "Urgent •");
        mouseClick(head);
        tryCompare(list, "visible", true);
        verify(!head.active && row(sb, indexOfView(id)).active);
        verify(bar(true).viewsOpen, "the open state survives a new sidebar");
        sb.toggleViews();
        tryCompare(list, "visible", false);
        verify(!JSON.parse(AppController.appSettingsJson).sidebarViewsOpen);
    }

    function test_flyouts_show_one_list_without_moving_the_buttons() {
        const sb = bar(true);
        const waits = findChild(sb, "sidebar-waits-button");
        const pings = findChild(sb, "sidebar-pings-button");
        const popup = findChild(sb, "sidebar-waits-popover");
        tryVerify(() => pings.y > waits.y && pings.height > 0);
        const y = pings.y;
        mouseClick(waits);
        tryCompare(popup, "opened", true);
        compare(popup.mode, "waits");
        verify(findChild(popup.contentItem, "sidebar-waits").visible);
        verify(!findChild(popup.contentItem, "sidebar-pings").visible);
        verify(popup.contentItem.mapToItem(sb, 0, 0).x >= sb.width);
        compare(pings.y, y);
        mouseClick(pings);
        tryCompare(popup, "mode", "pings");
        tryCompare(popup, "opened", true);
        verify(!findChild(popup.contentItem, "sidebar-waits").visible);
        verify(findChild(popup.contentItem, "sidebar-pings-add").visible);
        compare(pings.y, y);
        keyClick(Qt.Key_Escape);
        tryCompare(popup, "opened", false);
    }

    function test_keyboard_opens_the_first_wait_and_scrolls_a_long_list() {
        AppController.clearMrThreadsForTest();
        try {
            for (let i = 0; i < 16; ++i) {
                verify(AppController.setMrThreadsForTest("gitlab", "https://gitlab.example.org/demo/app/-/merge_requests/" + (80 + i),
                    "Review " + i, "ira", ["fin"], "fin", "[]"));
            }
            const sb = bar(true);
            const waits = findChild(sb, "sidebar-waits-button");
            const pop = findChild(sb, "sidebar-waits-popover");
            compare(waits.count, 16);
            sb._stopIn(waits).forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryCompare(pop, "opened", true);
            const list = findChild(pop.contentItem, "sidebar-activity-scroll");
            const focused = i => {
                const item = findChild(list, "sidebar-wait-" + i);
                return !!item && findChild(item, "sidebar-wait-open").activeFocus;
            };
            tryVerify(() => focused(0), 1200, "Enter should take focus into the list");
            tryVerify(() => list.interactive && list.height <= tc.height);
            for (let i = 1; i < 16; ++i) keyClick(Qt.Key_Down);
            tryVerify(() => focused(15) && list.contentY > 0);
            keyClick(Qt.Key_Escape);
            tryCompare(pop, "opened", false);
        } finally {
            AppController.clearMrThreadsForTest();
        }
    }

    function test_rail_offers_views_and_both_activity_lists() {
        const id = mkView("Today", "sbprobe");
        const sb = bar(false);
        const popup = findChild(sb, "sidebar-waits-popover");
        const rail = findChild(sb, "sidebar-waits-rail");
        tryVerify(() => rail.visible && rail.height > 0);
        mouseClick(rail);
        tryCompare(popup, "opened", true);
        compare(popup.mode, "both");
        verify(findChild(popup.contentItem, "sidebar-waits").visible);
        verify(findChild(popup.contentItem, "sidebar-pings").visible);
        mouseClick(rail);
        tryCompare(popup, "opened", false);
        mouseClick(findChild(sb, "sidebar-views-head"));
        tryCompare(popup, "opened", true);
        const list = findChild(popup.contentItem, "sidebar-rail-views");
        tryVerify(() => list.height > 0 && list.itemAtIndex(indexOfView(id)) !== null);
        let picked = "";
        sb.savedViewActivated.connect(v => { picked = v; });
        mouseClick(list.itemAtIndex(indexOfView(id)));
        tryCompare(popup, "opened", false);
        compare(picked, id);
    }

    function test_more_menu_opens_the_palette_and_keeps_settings_separate() {
        const sb = bar(true);
        const more = findChild(sb, "sidebar-more");
        verify(!findChild(sb, "sidebar-more-menu"));
        verify(!findChild(sb, "tools-popover"));
        let opened = 0;
        sb.paletteRequested.connect(() => { opened++; });
        verify(findChild(sb, "sidebar-section-settings").visible);
        mouseClick(more);
        const menu = findChild(sb, "sidebar-more-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        const actions = [];
        for (let i = 0; i < menu.count; i++) {
            const name = menu.itemAt(i).objectName;
            if (name.startsWith("sidebar-")) actions.push(name);
        }
        compare(actions, ["sidebar-palette", "sidebar-tools", "sidebar-customize", "sidebar-theme-toggle", "sidebar-hotkeys"]);
        mouseClick(menu.itemAt(1));
        tryVerify(() => opened === 1 && !menu.visible);
        verify(!findChild(sb, "tools-popover"), "the palette never needs the tools list");
        mouseClick(more);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_tools_keyboard_returns_one_level_at_a_time() {
        const sb = bar(false);
        verify(!findChild(sb, "sidebar-more-menu"));
        const trigger = findChild(sb, "sidebar-tools-btn");
        trigger.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        const menu = findChild(sb, "sidebar-more-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        verify(!findChild(sb, "tools-popover"));
        menu.currentIndex = 2;
        keyClick(Qt.Key_Return);
        tryVerify(() => !!findChild(sb, "tools-popover"));
        const tools = findChild(sb, "tools-popover");
        tryCompare(tools, "opened", true);
        tryVerify(() => !!tools.currentTool);
        const first = tools.currentTool;
        keyClick(Qt.Key_Down);
        tryVerify(() => tools.currentTool !== first);
        keyClick(Qt.Key_Up);
        compare(tools.currentTool, first);
        let back = false;
        tools.backRequested.connect(() => { back = true; });
        keyClick(Qt.Key_Escape);
        verify(back, "Esc must request a return to the parent menu");
        tryCompare(tools, "visible", false);
        tryCompare(menu, "opened", true);
        compare(menu.currentIndex, 2);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_tools_hover_keeps_parent_and_never_activates_a_command() {
        const sb = bar(false);
        let activated = "";
        sb.toolCommandRequested.connect(id => { activated = id; });
        mouseClick(findChild(sb, "sidebar-more"));
        const menu = findChild(sb, "sidebar-more-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        verify(!findChild(sb, "tools-popover"));
        const row = menu.itemAt(2);
        mouseMove(row, row.width / 2, row.height / 2);
        tryVerify(() => !!findChild(sb, "tools-popover"));
        const tools = findChild(sb, "tools-popover");
        tryCompare(tools, "opened", true);
        verify(menu.visible);
        compare(activated, "");
        const target = findChild(tools.contentItem, "tools-item-recap-open");
        mouseMove(target, target.width / 2, target.height / 2);
        verify(tools.visible);
        mouseClick(target);
        tryCompare(menu, "visible", false);
        tryCompare(tools, "visible", false);
        tryVerify(() => activated === "recap.open");
    }

    function test_screen_context_menus_are_created_for_the_requested_row_only() {
        Workspace.enterEdit();
        try {
            const id = Workspace.addCustomPage("My screen", "columns", "");
            const sb = bar(true);
            const nav = findChild(sb, "sidebar-navigation");
            const today = findChild(sb, "sidebar-section-today");
            const page = findChild(sb, "sidebar-custom-page-" + id);
            tryVerify(() => fullyIn(today, nav) && fullyIn(page, nav));
            verify(!findChild(sb, "sidebar-section-menu"));
            verify(!findChild(sb, "sidebar-page-menu"));
            mouseClick(today, 20, today.height / 2, Qt.RightButton);
            const sectionMenu = findChild(sb, "sidebar-section-menu");
            verify(!!sectionMenu);
            tryCompare(sectionMenu, "opened", true);
            compare(sectionMenu.targetId, "today");
            verify(!findChild(sb, "sidebar-page-menu"));
            keyClick(Qt.Key_Escape);
            tryCompare(sectionMenu, "visible", false);

            let opened = "";
            sb.customPageRequested.connect(pageId => { opened = pageId; });
            mouseClick(page, 20, page.height / 2, Qt.RightButton);
            const pageMenu = findChild(sb, "sidebar-page-menu");
            verify(!!pageMenu);
            tryCompare(pageMenu, "opened", true);
            compare(pageMenu.targetId, id);
            mouseClick(pageMenu.itemAt(0));
            tryCompare(pageMenu, "visible", false);
            compare(opened, id);
            verify(!findChild(sb, "sidebar-more-menu") && !findChild(sb, "tools-popover"));
        } finally {
            Workspace.cancelDraft();
        }
    }

    // ── the profile ──

    function test_a_long_profile_name_elides_with_the_full_name_spoken() {
        const pid = AppController.activeProfileId;
        const old = AppController.profileById(pid).name;
        AppController.renameProfile(pid, "Payments platform · checkout · a very long profile name");
        try {
            const sb = bar(true);
            const name = findChild(sb, "sidebar-profile-name");
            tryVerify(() => name.truncated, 1000);
            // After the row is laid out (a polish later).
            tryVerify(() => name.mapToItem(sb, name.width, 0).x <= sb.width, 1000,
                      "the name ends past the sidebar");
            const area = findChild(sb, "sidebar-profile");
            verify(area.Accessible.name.indexOf("a very long profile name") > 0, area.Accessible.name);
        } finally {
            AppController.renameProfile(pid, old);
        }
    }

    function test_eight_profiles_get_a_picker_with_search() {
        const home = AppController.activeProfileId;
        const made = [];
        while (AppController.profiles.length < 8) made.push(AppController.createProfile("sb-prof-" + made.length));
        AppController.activeProfileId = home;
        try {
            const sb = bar(true);
            verify(!findChild(sb.profileSwitcher, "sidebar-profile-picker"));
            const trigger = findChild(sb.profileSwitcher, "sidebar-profile");
            // The profile name acquires a width before the row is laid out.
            // Click once the full target is inside the clipped rail.
            tryVerify(() => trigger.visible && trigger.width > 0 && trigger.height > 0
                      && trigger.mapToItem(sb, 0, 0).x >= 0
                      && trigger.mapToItem(sb, trigger.width, 0).x <= sb.width);
            mouseClick(trigger);
            const picker = findChild(sb.profileSwitcher, "sidebar-profile-picker");
            verify(!!picker);
            tryCompare(picker, "opened", true);
            keyClick(Qt.Key_S); keyClick(Qt.Key_B); keyClick(Qt.Key_Minus);
            tryVerify(() => picker.matches.length === made.length, 1000, "the search did not narrow the list");
            keyClick(Qt.Key_Return);
            tryCompare(picker, "opened", false);
            verify(AppController.activeProfileId !== home);
        } finally {
            AppController.activeProfileId = home;
            for (const id of made) AppController.deleteProfile(id);
            AppController.clearPendingUndo();
            AppController.activeProfileId = home;
        }
    }

    // The sync dot (APP-186), next to the profile now.
    function test_git_sync_reports_last_result_and_pending_work() {
        const at = "2024-12-29T11:30:00Z";
        const s = {lastSyncedAt:at};
        const ok = I18n.gitSyncInfo(s, true);
        compare(ok.state, "ok");
        compare(ok.text, I18n.t("settings.sync.last").arg(I18n.fmtDateTime(new Date(at), "dayMonthYear")));
        compare(I18n.gitSyncInfo({}, true).state, "never");
        compare(I18n.gitSyncInfo({lastSyncedAt:"bad date"}, true).state, "never");
        for (const change of [{filesSkipped:2}, {conflictCount:3}, {needsReview:true}, {autoPaused:true}]) {
            const info = I18n.gitSyncInfo(Object.assign({}, s, change), true);
            compare(info.state, "warning");
            verify(info.text && info.text !== ok.text);
        }
        compare(I18n.gitSyncInfo({lastError:"offline", conflictCount:2}, true).state, "error");
        compare(I18n.gitSyncInfo({syncing:true, lastError:"offline"}, true).state, "busy");

        // The entire Settings row exposes the status, including keyboard focus.
        // A destination chosen but never approved cannot report a successful sync.
        const cfg = JSON.parse(AppController.appSettingsJson || "{}");
        cfg.gitSync = {remote:"/tmp/tabless-synthetic-status.git", autoSync:false};
        AppController.appSettingsJson = JSON.stringify(cfg);
        const sb = bar(true);
        const dot = findChild(sb, "sidebar-git-sync-dot");
        tryVerify(() => dot && dot.visible);
        compare(dot.info.state, "warning");
        compare(dot.color, Theme.warning);
        const row = findChild(sb, "sidebar-section-settings");
        verify(row.statusDetail.includes(dot.info.text));
    }

    function test_sync_dot_waits_400ms_and_goes_with_the_sync() {
        const ps = make('import TodoCpp; ProfileSwitcher { width: 180; height: 28; syncing: false }');
        compare(ps.syncDotDelay, 400);
        verify(!ps.syncDotDue(true, 1000, 1399));
        verify(ps.syncDotDue(true, 1000, 1400));
        verify(!ps.syncDotDue(false, 1000, 5000));
        ps.syncing = true;
        wait(200);
        verify(!ps.syncDotShown, "a quick pull flashed the dot");
        tryVerify(() => ps.syncDotShown, 1000, "a slow sync never said so");
        let asked = 0;
        ps.syncStatusRequested.connect(function () { asked++; });
        mouseClick(findChild(ps, "sidebar-sync-dot"));
        compare(asked, 1);
        ps.syncing = false;
        verify(!ps.syncDotShown, "the dot outlived the sync");
    }

    function test_shortcuts_are_in_the_catalog() {
        for (const id of ["section.today", "section.tasks", "section.knowledge", "view.settings", "rail.toggle", "task.new"])
            verify(AppController.shortcutFor(id).length > 0, id);
    }
}
