// Keyboard selection has to agree with the row visible in the popup,
// including after a desktop window shrinks or the UI scale increases.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SelectorKeys"
    when: windowShown
    property var win
    property string savedSettings

    Component {
        id: fixture
        Window {
            id: owner
            width: 1130
            height: 750
            visible: true
            property alias box: box
            property alias menu: actions
            property int selected: 0
            property int commits: 0
            AppComboBox {
                id: box
                width: Theme.px(215)
                x: owner.width - width - Theme.spLg
                y: owner.height - height - Theme.spLg
                currentIndex: owner.selected
                onActivated: index => { owner.selected = index; ++owner.commits; }
            }
            AppMenu {
                id: actions
                AppMenuHeader { text: "Actions" }
                AppMenuItem { text: "Build" }
                AppMenuItem { text: "Old job"; visible: false }
                AppMenuItem { text: "Disabled"; enabled: false }
                AppMenuSeparator {}
                AppMenuItem { text: "Deploy" }
                AppMenuItem { text: "Restart" }
                AppMenuItem { text: "Logs" }
                AppMenuItem { text: "Settings" }
                AppMenuItem { text: "Review" }
                AppMenuItem { text: "Compare" }
                AppMenuItem { text: "Details" }
                AppMenuItem { text: "Xcode" }
                AppMenuItem { text: "Archive"; enabled: false }
            }
        }
    }

    function scale(s) {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.appearance = Object.assign({}, settings.appearance || {}, {uiScale: s});
        AppController.appSettingsJson = JSON.stringify(settings);
        tryCompare(Theme, "scale", s);
    }

    function init() {
        tc.savedSettings = AppController.appSettingsJson;
        scale(1);
        tc.win = createTemporaryObject(fixture, tc);
        verify(!!tc.win);
        const names = [];
        for (let i = 0; i < 96; i++) names.push(i === 78 ? "Xero" : i === 79 ? "Xenia" : "Module " + (i + 1));
        tc.win.box.model = names;
        tc.win.requestActivate();
        tryCompare(tc.win, "active", true);
        tc.win.box.forceActiveFocus(Qt.TabFocusReason);
        tryCompare(tc.win.box, "activeFocus", true);
        mouseMove(tc.win.contentItem, 8, 8);
    }

    function cleanup() {
        if (tc.win) {
            tc.win.box.popup.close();
            tc.win.menu.close();
            tc.win.hide();
        }
        AppController.appSettingsJson = tc.savedSettings;
        tc.Window.window.requestActivate();
        tc.win = null;
    }

    function checkGeometry(popup, list) {
        tryVerify(() => {
            const p = popup.contentItem.mapToItem(tc.win.contentItem, -popup.leftPadding, -popup.topPadding);
            return p.x >= -1 && p.y >= -1 && p.x + popup.width <= tc.win.width + 1 && p.y + popup.height <= tc.win.height + 1;
        }, 2000, "the popup moved beyond the resized window");
        tryVerify(() => {
            const row = list.currentItem;
            if (!row) return false;
            const y = row.mapToItem(list, 0, 0).y;
            return y >= -1 && y + row.height <= list.height + 1;
        }, 2000, "the keyboard selection disappeared from the viewport");
    }

    function shrink() {
        tc.win.width = 750;
        tc.win.height = 328;
        scale(1.5);
        wait(180);
    }

    function test_combo_keeps_its_binding_and_commits_the_row_the_user_sees_data() {
        return [{tag: "Return", key: Qt.Key_Return}, {tag: "Space", key: Qt.Key_Space}];
    }

    function test_combo_keeps_its_binding_and_commits_the_row_the_user_sees(data) {
        const box = tc.win.box;
        keyClick(Qt.Key_X);
        tryCompare(box.popup, "opened", true);
        compare(box.popup.contentItem.currentIndex, 78);
        checkGeometry(box.popup, box.popup.contentItem);
        keyClick(Qt.Key_Down);
        compare(box.popup.contentItem.currentIndex, 79);
        keyClick(data.key);
        tryCompare(box.popup, "visible", false);
        compare(tc.win.selected, 79);
        compare(tc.win.commits, 1);
        tc.win.selected = 9;
        tryCompare(box, "currentIndex", 9);
    }

    function test_open_combo_uses_pages_and_keeps_the_unsaved_choice_visible_on_resize() {
        const box = tc.win.box;
        mouseClick(box, box.width - 8, box.height / 2);
        tryCompare(box.popup, "opened", true);
        const list = box.popup.contentItem;
        keyClick(Qt.Key_PageDown);
        tryVerify(() => list.currentIndex > 1);
        keyClick(Qt.Key_End);
        tryCompare(list, "currentIndex", box.count - 1);
        checkGeometry(box.popup, list);
        shrink();
        checkGeometry(box.popup, list);
        keyClick(Qt.Key_Home);
        tryCompare(list, "currentIndex", 0);
        keyClick(Qt.Key_Escape);
        tryCompare(box.popup, "visible", false);
        compare(tc.win.selected, 0);
        compare(tc.win.commits, 0);
        verify(box.activeFocus);
    }

    function test_repeated_initials_cycle_unless_the_actual_name_has_both_letters() {
        const box = tc.win.box;
        keyClick(Qt.Key_X);
        tryCompare(box.popup, "opened", true);
        compare(box.typedIndex, 78);
        keyClick(Qt.Key_X);
        compare(box.typedIndex, 79);
        keyClick(Qt.Key_X);
        compare(box.typedIndex, 78);
        keyClick(Qt.Key_Escape);
        tryCompare(box.popup, "visible", false);
        box.model = ["Платформа", "Олег", "ООО Вектор", "Ольга", "Токио"];
        box.typeAhead("О");
        tryCompare(box.popup, "opened", true);
        compare(box.typedIndex, 1);
        box.typeAhead("о");
        compare(box.typedIndex, 2);
        keyClick(Qt.Key_Escape);
        tryCompare(box.popup, "visible", false);
        box.typeAhead("Ток");
        tryCompare(box.popup, "opened", true);
        compare(box.typedIndex, 4);
    }

    function test_combo_rechecks_the_address_of_a_same_named_row() {
        const options = createTemporaryQmlObject("import QtQuick; ListModel {}", tc.win.contentItem);
        options.append({label: "Local", address: "profile-a/work-1"});
        options.append({label: "Xcode", address: "profile-a/work-2"});
        const box = tc.win.box;
        box.textRole = "label";
        box.valueRole = "address";
        box.model = options;
        keyClick(Qt.Key_X);
        tryCompare(box.popup, "opened", true);
        compare(box.typedIndex, 1);
        options.setProperty(1, "address", "profile-b/work-2");
        keyClick(Qt.Key_Return);
        tryCompare(box.popup, "visible", false);
        compare(tc.win.selected, 0);
        compare(tc.win.commits, 0);
    }

    function test_manual_scroll_is_kept_until_a_cursor_key_is_pressed_data() {
        return [{tag: "wheel", resizeFirst: false}, {tag: "pending-resize", resizeFirst: true}];
    }

    function test_manual_scroll_is_kept_until_a_cursor_key_is_pressed(data) {
        if (data.resizeFirst) {
            const settings = JSON.parse(AppController.appSettingsJson || "{}");
            settings.appearance = Object.assign({}, settings.appearance || {}, {reducedMotion: true});
            AppController.appSettingsJson = JSON.stringify(settings);
            tryCompare(ScrollFeel, "duration", 0);
        }
        const page = createTemporaryQmlObject('import TodoCpp; ChoicePopup { objectName:"page"; pageTitle:"Feature"; choices:[]; selectedIds:[] }', tc.win.box);
        const source = [];
        for (let i = 0; i < 80; ++i) source.push({id:"v"+i, label:"Feature "+i});
        page.choices = source;
        page.open();
        tryCompare(page, "opened", true);
        const values = findChild(page.contentItem, "page-values");
        keyClick(Qt.Key_Down);
        tryCompare(values, "activeFocus", true);
        checkGeometry(page, values);
        waitForPolish(values);
        mouseMove(values, 80, 80);
        if (data.resizeFirst) {
            // A wheel step before the next layout pass wins over the old
            // cursor. With reduced motion all three steps finish immediately.
            const before = values.width;
            page.width -= 6;
            page.contentItem.ensurePolished();
            verify(values.width < before);
        }
        for (let i = 0; i < 3; ++i) mouseWheel(values, 80, 80, 0, -240);
        tryVerify(() => values.contentY > 80);
        wait(ScrollFeel.duration + 50);
        compare(values.currentIndex, 0);
        verify(values.contentY > values.currentItem.height, "pending layout undid the wheel movement");
        shrink();
        verify(values.contentY > values.currentItem.height, "resize returned to the keyboard cursor");
        keyClick(Qt.Key_Down);
        tryCompare(values, "currentIndex", 1);
        checkGeometry(page, values);
        page.close();
    }

    function test_filter_reopens_at_the_checked_row_and_returns_to_search() {
        const page = createTemporaryQmlObject('import TodoCpp; ChoicePopup { objectName:"filters"; pageTitle:"Feature"; choices:[]; selectedIds:["v27"] }', tc.win.box);
        const source = [];
        for (let i = 0; i < 50; ++i) source.push({id:"v"+i, label:"Feature "+i});
        page.choices = source;
        let picked = "";
        page.picked.connect(id => picked = id);
        page.open();
        tryCompare(page, "opened", true);
        const input = findChild(page.contentItem, "filters-find");
        const values = findChild(page.contentItem, "filters-values");
        tryCompare(input, "activeFocus", true);
        keyClick(Qt.Key_Down);
        tryCompare(values, "activeFocus", true);
        compare(values.currentIndex, 27);
        keyClick(Qt.Key_PageDown);
        verify(values.currentIndex > 28);
        shrink();
        checkGeometry(page, values);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        tryCompare(input, "activeFocus", true);
        input.text = "Feature 4";
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(picked, "v40");
        keyClick(Qt.Key_Escape);
        tryCompare(input, "text", "");
        tryCompare(input, "activeFocus", true);
        keyClick(Qt.Key_Down);
        compare(values.currentIndex, 27);
        keyClick(Qt.Key_End);
        compare(values.currentIndex, 49);
        keyClick(Qt.Key_Home);
        compare(values.currentIndex, 0);
        page.close();
        tryCompare(page, "visible", false);
        page.open();
        tryCompare(page, "opened", true);
        tryCompare(values, "currentIndex", 27);
        page.close();
    }

    function test_menu_accepts_the_first_letter_without_an_initial_down() {
        const menu = tc.win.menu;
        menu.popup(tc.win.contentItem, tc.win.width - 6, tc.win.height - 6);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_X);
        tryCompare(menu, "currentIndex", 12);
        shrink();
        checkGeometry(menu, menu.contentItem);
        keyClick(Qt.Key_Home);
        tryCompare(menu, "currentIndex", 1);
        keyClick(Qt.Key_Down);
        compare(menu.currentIndex, 5);
        keyClick(Qt.Key_Up);
        compare(menu.currentIndex, 1);
        keyClick(Qt.Key_PageDown);
        verify(menu.currentIndex >= 5);
        keyClick(Qt.Key_End);
        tryCompare(menu, "currentIndex", 12);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_hovered_menu_goes_back_one_layer_data() {
        return [{tag: "Escape", key: Qt.Key_Escape}, {tag: "Left", key: Qt.Key_Left}];
    }

    function test_hovered_menu_goes_back_one_layer(data) {
        const menu = tc.win.menu;
        const child = createTemporaryQmlObject('import TodoCpp; AppMenu { AppMenuItem {text:"15 min"} AppMenuItem {text:"30 min"} }', tc.win.contentItem);
        const owner = menu.itemAt(5);
        owner.listProvider = () => child;
        menu.popup(tc.win.contentItem, 64, 42);
        tryCompare(menu, "opened", true);
        waitForPolish(menu.contentItem);
        mouseMove(owner, 24, owner.height / 2);
        tryCompare(owner, "hovered", true);
        tryCompare(child, "opened", true);
        keyClick(Qt.Key_Down);
        keyClick(data.key);
        tryCompare(child, "visible", false);
        tryCompare(menu, "opened", true);
        tryCompare(menu, "currentIndex", 5);
        tryCompare(owner, "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_search_fields_page_options_without_losing_text_focus() {
        const zone = createTemporaryQmlObject("import TodoCpp; ZonePicker {}", tc.win.contentItem);
        zone.openFor("Europe/Paris", new Date(), 12);
        tryCompare(zone, "opened", true);
        const input = findChild(zone.contentItem, "zone-input");
        const zones = findChild(zone.contentItem, "zone-list");
        input.text = "UTC+1";
        tryVerify(() => zones.count > 3);
        waitForPolish(zones);
        keyClick(Qt.Key_PageDown);
        verify(zone.index > 1);
        verify(input.activeFocus);
        input.clear();
        tryVerify(() => zone.rows[zone.index].id === "Europe/Paris");
        keyClick(Qt.Key_Escape);
        tryCompare(zone, "visible", false);
        const people = createTemporaryQmlObject("import TodoCpp; PersonPicker { pickOnly: true }", tc.win.contentItem);
        people.open_();
        tryCompare(people, "opened", true);
        const search = findChild(people.contentItem, "person-picker-search");
        const list = findChild(people.contentItem, "person-picker-choices");
        const names = [];
        for (let i = 1; i <= 25; ++i) names.push({name:"Alex " + i, handle:"alex" + i, personId:"p" + i});
        people.candidates = names;
        tryCompare(list, "count", 25);
        waitForPolish(list);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => people.current > 1);
        shrink();
        checkGeometry(people, list);
        verify(search.activeFocus);
        search.text = "Alex";
        tryCompare(people, "current", 0);
        keyClick(Qt.Key_PageUp);
        compare(people.current, 0);
        keyClick(Qt.Key_Up);
        compare(people.current, people.matches.length);
        keyClick(Qt.Key_PageDown);
        compare(people.current, people.matches.length);
        keyClick(Qt.Key_Escape);
        tryCompare(people, "visible", false);
    }
}
