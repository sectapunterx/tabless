// Settings → Appearance → Theme (qml/ThemeSettings.qml): picking a theme per
// slot, editing a token (a built-in is copied first), reset, import, delete.
// The harness plays SettingsView: every setKey lands in settings.appearance
// and in AppController.appSettingsJson, which is what Theme repaints from.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/ThemePresets.js" as Presets

TestCase {
    id: tc
    name: "ThemeSettings"
    when: windowShown
    visible: true
    width: 900
    height: 1400

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""
    property string savedTheme: ""

    function init() {
        savedSettings = AppController.appSettingsJson;
        savedTheme = AppController.theme;
        // These start from Classic dark; the default dark is Tabless (heap-ink) since 0.8.0.
        AppController.appSettingsJson = JSON.stringify({ appearance: { darkPreset: "deepwater" } });
        AppController.theme = "dark";
    }
    function cleanup() {
        AppController.appSettingsJson = savedSettings;
        AppController.theme = savedTheme;
    }

    function make() {
        const ts = createTemporaryQmlObject('import TodoCpp; ThemeSettings { width: 880 }', host);
        verify(ts !== null);
        ts.setKey.connect(function (key, value) {
            const a = Object.assign({}, ts.appearance);
            a[key] = value;
            ts.appearance = a;
            AppController.appSettingsJson = JSON.stringify({ appearance: a });
        });
        // Theme cards wrap onto more rows than one; the Flow places them on
        // polish, so a click before that lands on whatever sits there first.
        waitForRendering(ts);
        return ts;
    }

    function test_a_card_click_fills_the_showing_slot() {
        const ts = make();
        const card = findChild(ts, "theme-card-porcelain");
        verify(card !== null);
        mouseClick(card);
        compare(ts.appearance.darkPreset, "porcelain");
        compare(ts.appearance.lightPreset, undefined);
        compare(Theme.activePresetId, "porcelain");
        compare(String(Theme.bg), "#f3f6fb");
    }

    function test_builtin_palettes_for_both_languages() {
        const ts = make();
        const previous = AppController.language;
        compare(Presets.DEFAULT_DARK, "heap-ink");
        compare(Presets.DEFAULT_LIGHT, "porcelain");
        for (const locale of ["ru", "en"]) {
            AppController.language = locale;
            compare(ts.themes.map(t => ts.nameOf(t)).join("|"), "Tabless Default|Deepwater|Ember|Aurora|Orchid|Porcelain|Linen");
        }
        AppController.language = previous;
    }

    // 0.9.4: a profile whose colour was never picked (the old default
    // #5cc2dd) shows the theme's accent; a picked colour stays.
    function test_profile_dot_follows_the_accent_unless_picked() {
        compare(String(Theme.profileInk("#5cc2dd")), String(Theme.accent));
        compare(String(Theme.profileInk("")), String(Theme.accent));
        compare(String(Theme.profileInk("#c48e8a")), "#c48e8a");
    }

    function test_keyboard_navigation_and_copy_category() {
        failOnWarning(/Cannot set activeFocusOnTab/);
        const ts = make();
        const selected = findChild(ts, "theme-card-area-deepwater");
        verify(selected && selected.activeFocusOnTab);
        selected.forceActiveFocus();
        keyClick(Qt.Key_Right);
        tryCompare(Theme, "activePresetId", "ember");
        tryVerify(() => findChild(ts, "theme-card-area-ember").activeFocus);
        keyClick(Qt.Key_End);
        tryCompare(Theme, "activePresetId", "linen");
        tryVerify(() => findChild(ts, "theme-card-area-linen").activeFocus);
        keyClick(Qt.Key_Home);
        tryCompare(Theme, "activePresetId", "heap-ink");
        const copy = ts.duplicate("ember");
        compare(Presets.category(ts._custom(copy), ts.customs), "low");
        compare(Presets.category({ id: "a", from: "b", colors: { text: "#ffffff", bg: "#000000" } },
                                 [{ id: "b", from: "a" }]), "high");
    }

    // The colour editor opens folded; the header unfolds it.
    function test_colour_editor_folds() {
        const ts = make();
        verify(!ts.colorsOpen);
        const row = findChild(ts, "theme-token-danger");
        verify(row !== null);
        verify(!row.parent.parent.visible, "token rows show while folded");
        mouseClick(findChild(ts, "theme-colors-header"));
        verify(ts.colorsOpen);
        tryVerify(() => row.parent.parent.visible);
    }

    // Editing a built-in leaves it alone: a copy is made, put in the slot,
    // and carries the edit.
    function test_editing_a_builtin_edits_a_copy() {
        const ts = make();
        const hex = findChild(ts, "theme-hex-danger");
        verify(hex !== null);
        hex.text = "#ff00aa";
        hex.accepted();

        compare(ts.customs.length, 1);
        const id = ts.customs[0].id;
        compare(ts.appearance.darkPreset, id);
        compare(ts.customs[0].from, "deepwater");
        compare(ts.customs[0].base, "dark");
        compare(String(Theme.danger), "#ff00aa");
        // everything else is still Deepwater
        compare(String(Theme.bg), "#101824");
        // a second edit lands on the same copy
        ts.setToken("warning", "#123456");
        compare(ts.customs.length, 1);
        compare(String(Theme.warning), "#123456");
    }

    function test_reset_returns_a_token_to_its_origin() {
        const ts = make();
        ts.setToken("success", "#010203");
        compare(String(Theme.success), "#010203");
        ts.resetToken("success");
        compare(String(Theme.success), "#7cd9ad");
    }

    function test_an_invalid_hex_is_not_stored() {
        const ts = make();
        ts.setToken("danger", "red");
        compare(ts.customs.length, 0);
        compare(String(Theme.danger), "#ff9087");
    }

    function test_picker_stages_edits_and_escape_preserves_the_builtin() {
        const ts = make();
        ts.colorsOpen = true;
        const filter = findChild(ts, "theme-token-filter");
        filter.text = "danger";
        waitForRendering(ts);
        const button = findChild(ts, "theme-swatch-area-danger");
        const picker = findChild(ts, "theme-picker");
        verify(button && picker);
        button.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryCompare(picker, "opened", true);
        const hex = findChild(picker.contentItem, "cp-hex");
        tryVerify(() => hex && hex.activeFocus);
        const alpha = findChild(picker.contentItem, "cp-alpha");
        alpha.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Left);
        verify(picker.alpha < 1);
        const revert = findChild(picker.contentItem, "cp-revert");
        verify(revert && revert.visible && revert.enabled);
        mouseClick(revert);
        tryVerify(() => hex.activeFocus && hex.selectedText === picker.original);
        compare(picker.alpha, 1);
        verify(!revert.enabled);
        compare(ts.customs.length, 0);
        alpha.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Left);
        verify(picker.alpha < 1);
        compare(ts.customs.length, 0);
        keyClick(Qt.Key_Escape);
        tryCompare(picker, "visible", false);
        tryVerify(() => button.activeFocus);
        compare(ts.customs.length, 0);
        compare(String(Theme.danger), "#ff9087");
        keyClick(Qt.Key_Return);
        tryCompare(picker, "opened", true);
        hex.text = "#80ABCDEF";
        keyClick(Qt.Key_Return);
        tryCompare(picker, "visible", false);
        compare(ts.customs.length, 1);
        compare(ts.current.colors.danger, "#80abcdef");
        compare(ts.customs[0].from, "deepwater");
    }

    function test_filter_empty_clear_then_collapse_and_no_copy_for_unchanged_color() {
        const ts = make();
        ts.setToken("danger", "#FF9087");
        compare(ts.customs.length, 0);
        ts.colorsOpen = true;
        const filter = findChild(ts, "theme-token-filter");
        filter.text = "zz_no_such_color";
        compare(ts.matchingTokens.length, 0);
        filter.text = I18n.tLang(I18n.lang === "en" ? "ru" : "en", "theme.token.danger");
        verify(ts.matchingTokens.some(t => t.key === "danger"));
        verify(ts.cancelSettingsEdit());
        compare(filter.text, "");
        verify(ts.colorsOpen);
        verify(ts.cancelSettingsEdit());
        verify(!ts.colorsOpen);
    }

    function test_unique_rename_escape_and_cancel_delete() {
        const ts = make();
        const id = ts.duplicate("deepwater");
        ts.rename("Night");
        const second = ts.duplicate(id);
        ts.rename("  night  ");
        compare(ts._custom(second).name, "night (2)");
        const name = findChild(ts, "theme-name");
        name.forceActiveFocus(Qt.TabFocusReason);
        name.text = "Pending name";
        verify(name.cancelSettingsEdit());
        const remove = findChild(ts, "theme-delete");
        remove.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => remove.armed);
        verify(remove.cancelSettingsEdit());
        verify(!remove.armed);
        compare(ts._custom(second).name, "night (2)");
        compare(ts.customs.length, 2);
    }

    function test_import_adds_a_theme_and_rejects_junk() {
        const ts = make();
        verify(!ts.importText("{ nope"));
        verify(ts.importError.length > 0);
        verify(!ts.importText(JSON.stringify({ colors: { nope: "#123456" } })));
        compare(ts.customs.length, 0);

        verify(ts.importText(JSON.stringify({ name: "Paper", base: "light", colors: { bg: "#fafafa", danger: "#aa0000" } })));
        compare(ts.importError, "");
        compare(ts.customs.length, 1);
        compare(ts.customs[0].name, "Paper");
        compare(Theme.activePresetId, ts.customs[0].id);
        compare(String(Theme.bg), "#fafafa");
        compare(String(Theme.danger), "#aa0000");
        // tokens the file did not name come from heap. light
        compare(String(Theme.panel), "#ffffff");
        compare(Theme.dark, false);
    }

    function test_narrow_editor_keeps_labels_and_hex_fields_readable() {
        const ts = make();
        ts.duplicate("orchid");
        ts.colorsOpen = true;
        ts.width = Theme.px(172);
        const get = name => findChild(ts, "theme-" + name);
        const label = get("label-textOnAccent");
        const hex = get("hex-textOnAccent");
        tryVerify(() => label.visible && label.width >= ts.width - 1);
        tryVerify(() => hex.mapToItem(label, 0, 0).y >= label.height - 1);
        for (const id of ["gallery", "name", "import-field", "token-filter", "swatch-textOnAccent", "hex-textOnAccent", "reset-textOnAccent"]) {
            const it = get(id);
            tryVerify(() => it.width > 0 && it.mapToItem(ts, it.width, 0).x <= ts.width + 1, 1000, id);
        }
        ts.width = Theme.px(450);
        tryVerify(() => label.mapToItem(hex, label.width, 0).x <= 0);
    }

    function test_import_keeps_card_navigation_and_meeting_colours() {
        const ts = make();
        const source = Presets.resolve("orchid", [], "dark");
        verify(ts.importText(Presets.exportJson(source.id, [], source.base)));
        for (const key of Presets.EXTRA_KEYS)
            compare(ts.current.colors[key], source.colors[key], key);

        // A legacy theme can deliberately derive the sidebar from bg2.
        // Missing optional surfaces must not become those of another palette.
        verify(ts.importText(JSON.stringify({name:"Legacy", colors:{bg2:"#091645", card:"invalid"}})));
        compare(String(Theme.surfaceNav), "#091645");
        for (const key of Presets.EXTRA_KEYS)
            compare(ts.current.colors[key], undefined, key);
        verify(ts.importText(JSON.stringify({name:"Partial", colors:{card:"#AAbbCC", meetingBg:"#7090BFaa"}})));
        compare(ts.current.colors.card, "#aabbcc");
        compare(ts.current.colors.meetingBg, "#7090bfaa");
    }

    function test_deleting_the_theme_in_a_slot_resets_that_slot() {
        const ts = make();
        const id = ts.duplicate("deepwater");
        compare(Theme.activePresetId, id);
        ts.remove(id);
        compare(ts.customs.length, 0);
        compare(ts.appearance.darkPreset, "deepwater");
        compare(Theme.activePresetId, "deepwater");
        // built-ins cannot be deleted
        ts.remove("deepwater");
        compare(Theme.activePresetId, "deepwater");
    }

    // UX-28: deleting a copy lands the slot on the theme it was copied from,
    // not on slot default — a copy of a copy included.
    function test_deleting_a_copy_falls_back_to_its_source() {
        const ts = make();
        ts.pick("aurora");
        const copy = ts.duplicate("aurora");
        const copyOfCopy = ts.duplicate(copy);
        compare(Theme.activePresetId, copyOfCopy);
        ts.remove(copyOfCopy);
        compare(ts.appearance.darkPreset, "aurora");
        ts.pick(copy);
        ts.remove(copy);
        compare(Theme.activePresetId, "aurora");
    }

    // APP-127: a second copy of the same theme is "… (2)", not a twin.
    function test_a_second_copy_gets_a_number() {
        const ts = make();
        const a = ts.duplicate("deepwater");
        const b = ts.duplicate("deepwater");
        const first = ts._custom(a).name;
        compare(ts._custom(b).name, first + " (2)");
    }

    function test_rename_and_base() {
        const ts = make();
        ts.duplicate("deepwater");
        ts.rename("  Night  ");
        compare(ts.current.name, "Night");
        ts.setBase("light");
        compare(ts.customs[0].base, "light");
        compare(Theme.dark, false);
    }

    // The editor offers a row for every token, grouped.
    function test_every_token_has_a_row() {
        const ts = make();
        for (const key of ["bg", "danger", "toastBg", "scrim", "p0", "stBlocked", "nowLine", "synKeyword", "mdLink", "textOnAccent"])
            verify(findChild(ts, "theme-token-" + key) !== null, key + " row missing");
    }
}
