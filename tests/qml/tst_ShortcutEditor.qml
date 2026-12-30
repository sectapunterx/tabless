// The menu, the cheat sheet and Settings now edit the same catalogue.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/KeyRules.js" as KeyRules
import "../../qml/SettingsIndex.js" as Idx

TestCase {
    id: tc
    name: "ShortcutEditor"
    when: windowShown
    visible: true
    width: 1100
    height: 720

    Item { id: host; anchors.fill: parent }
    property var sv
    property var panel

    function init() {
        AppController.keymapScheme = "classic";
        AppController.resetAllShortcuts();
        sv = createTemporaryQmlObject("import TodoCpp; SettingsView { anchors.fill: parent }", host);
        verify(sv !== null);
        sv.openSection("shortcuts");
        tryVerify(() => {
            panel = findChild(sv, "shortcut-editor");
            return !!panel && panel.visible && panel.rows.length > 0;
        }, 4000);
    }
    function cleanup() {
        sv.visible = false;
        AppController.resetAllShortcuts();
        panel = null;
        sv = null;
    }
    function field(id) {
        const f = findChild(panel, "hotkey-chip-" + id);
        verify(!!f && f.visible && f.activeFocusOnTab, "missing shortcut button for " + id);
        return f;
    }
    function start(id) {
        field(id).forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(panel.capturingId, id);
        verify(panel.capturing);
    }

    function test_system_activations_are_recorded_only_while_the_chip_has_focus() {
        const previous = AppController.shortcutFor("view.archive");
        const registered = AppController.shortcutFor("companion.open");
        start("view.archive");
        tryCompare(panel, "recordGlobalKeys", true);
        AppController.globalShortcutRecorded(registered);
        compare(panel.conflictId, "companion.open");
        compare(panel.candidate, registered);
        compare(AppController.shortcutFor("view.archive"), previous);
        // A portal activation contains no trustworthy key sequence.
        AppController.globalShortcutRecorded("");
        verify(panel.pending && !panel.canReplace);
        verify(panel.reserved.length > 0);
        compare(panel.candidate, "");
        compare(AppController.shortcutFor("view.archive"), previous);
        field("task.new").forceActiveFocus();
        tryCompare(panel, "recordGlobalKeys", false);
        tryCompare(panel, "capturing", false);
        AppController.globalShortcutRecorded(registered);
        compare(panel.candidate, "");
        start("view.archive");
        tryCompare(panel, "recordGlobalKeys", true);
        keyClick(Qt.Key_Escape);
        tryCompare(panel, "recordGlobalKeys", false);
        compare(AppController.shortcutFor("companion.open"), registered);
    }

    function test_editor_starts_idle_and_has_the_right_labels() {
        verify(!panel.capturing);
        compare(panel.capturingId, "");
        compare(AppController.shortcutLabel(""), "");
        compare(AppController.shortcutLabel("__no_such_action__"), "");
        const expected = AppController.shortcutLabel("palette.open");
        verify(expected.length > 0);
        compare(field("palette.open").Accessible.name, expected);
        verify(field("palette.open.alt").Accessible.name.includes(expected));
    }

    function test_leaving_a_section_or_settings_stops_capture() {
        start("task.new");
        sv.openSection("appearance");
        tryCompare(panel, "capturingId", "");
        verify(!panel.capturing);
        sv.openSection("shortcuts");
        tryVerify(() => panel.visible);
        start("task.new");
        sv.visible = false;
        tryCompare(panel, "capturingId", "");
        verify(!panel.capturing);
    }

    function test_commit_releases_capture_and_returns_focus() {
        start("view.archive");
        keyClick(Qt.Key_Y, Qt.ControlModifier | Qt.ShiftModifier);
        compare(panel.conflictId, "task.copyLink");
        verify(panel.canReplace);
        keyClick(Qt.Key_Return);
        compare(panel.capturingId, "");
        verify(!panel.capturing);
        compare(AppController.shortcutFor("view.archive"), "Ctrl+Shift+Y");
        tryVerify(() => field("view.archive").activeFocus);
    }

    function test_zoom_keys_record_even_when_the_key_produces_no_text() {
        compare(KeyRules.groupOf("zoom.in"), "views");
        compare(KeyRules.groupOf("zoom.reset"), "views");
        start("zoom.in");
        keyClick(Qt.Key_Equal, Qt.ControlModifier | Qt.AltModifier);
        compare(AppController.shortcutFor("zoom.in"), "Ctrl+Alt+=");
    }

    function test_enter_on_chip_starts_capture_not_unbind() {
        const before = AppController.shortcutFor("section.tasks");
        verify(before.length > 0);
        field("section.tasks").forceActiveFocus();
        keyClick(Qt.Key_X);
        compare(panel.capturingId, "");
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("section.tasks"), before);
        compare(panel.capturingId, "section.tasks");
        keyClick(Qt.Key_Escape);
        compare(panel.capturingId, "");
        compare(AppController.shortcutFor("section.tasks"), before);
    }

    function test_space_is_recorded_as_a_named_key() {
        start("view.archive");
        keyClick(Qt.Key_Space, Qt.ControlModifier | Qt.AltModifier);
        compare(panel.conflictId, "companion.open");
        verify(panel.canReplace);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("view.archive"), "Ctrl+Alt+Space");
    }

    function test_builtin_keys_cannot_be_taken() {
        const before = AppController.shortcutFor("task.new");
        start("task.new");
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("task.new"), before);
    }

    function test_conflict_focus_can_return_to_recording_or_leave_without_losing_a_key() {
        const previous = AppController.shortcutFor("view.archive");
        const occupied = AppController.shortcutFor("task.copyLink");
        start("view.archive");
        keyClick(Qt.Key_Y, Qt.ControlModifier | Qt.ShiftModifier);
        tryVerify(() => !!findChild(panel, "settings-keys-other"));
        const other = findChild(panel, "settings-keys-other");
        const replace = findChild(panel, "settings-keys-replace");
        keyClick(Qt.Key_Tab);
        tryVerify(() => replace.activeFocus);
        keyClick(Qt.Key_Tab);
        tryVerify(() => other.activeFocus);
        keyClick(Qt.Key_Return);
        tryVerify(() => field("view.archive").activeFocus);
        verify(panel.capturing && !panel.pending);
        keyClick(Qt.Key_Y, Qt.ControlModifier | Qt.ShiftModifier);
        keyClick(Qt.Key_Tab);
        tryVerify(() => findChild(panel, "settings-keys-replace").activeFocus);
        const search = findChild(panel, "settings-keys-search");
        search.forceActiveFocus();
        tryVerify(() => !panel.capturing);
        compare(AppController.shortcutFor("view.archive"), previous);
        compare(AppController.shortcutFor("task.copyLink"), occupied);
    }

    function test_reset_cannot_silently_unbind_another_action() {
        const id = "palette.open.alt";
        const original = AppController.shortcutFor(id);
        const takenBy = "view.archive";
        verify(AppController.setShortcut(takenBy, original));
        compare(AppController.shortcutFor(id), "");
        const reset = findChild(panel, "hotkeys-reset-" + id);
        reset.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(panel.conflictId, takenBy);
        verify(panel.capturing && panel.pending && panel.resetting);
        compare(AppController.shortcutFor(takenBy), original);
        keyClick(Qt.Key_Escape);
        verify(!panel.capturing);
        compare(AppController.shortcutFor(takenBy), original);
        reset.forceActiveFocus();
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor(id), original);
        compare(AppController.shortcutFor(takenBy), "");
    }

    function test_reset_all_needs_a_deliberate_confirmation() {
        AppController.setShortcut("view.archive", "Ctrl+Shift+Y");
        const reset = findChild(panel, "settings-keys-reset-all");
        verify(reset);
        const fold = findChild(panel, "settings-more-click");
        const wasOpen = reset.visible;
        if (!wasOpen) {
            fold.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Right);
            tryCompare(reset, "visible", true);
        }
        const button = findChild(reset, "settings-keys-reset-all-reset-click");
        button.forceActiveFocus(Qt.TabFocusReason);
        verify(button.activeFocus);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("view.archive"), "Ctrl+Shift+Y");
        verify(reset.armed);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("view.archive"), "Ctrl+Shift+Y");
        keyClick(Qt.Key_Escape);
        verify(!reset.armed);
        compare(AppController.shortcutFor("view.archive"), "Ctrl+Shift+Y");
        button.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Space);
        verify(reset.armed);
        wait(650);
        keyClick(Qt.Key_Return);
        verify(AppController.shortcutFor("view.archive") !== "Ctrl+Shift+Y");
        verify(!reset.armed);
        if (!wasOpen) {
            fold.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Left);
            tryCompare(reset, "visible", false);
        }
    }

    function test_the_catalogue_is_complete_and_grouped_in_both_schemes() {
        for (const scheme of ["classic", "vim"]) {
            AppController.keymapScheme = scheme;
            const rows = panel.rows;
            const seen = {};
            let last = -1;
            for (const row of rows) {
                const g = KeyRules.shortcutGroups.indexOf(row.group);
                verify(g >= 0 && g >= last);
                compare(row.first, g !== last);
                last = g;
                verify(I18n.t("hotkeys.group." + row.group) !== "hotkeys.group." + row.group);
                for (const b of row.bindings) {
                    verify(!seen[b.id], b.id + " listed twice");
                    seen[b.id] = true;
                    compare(KeyRules.baseId(b.id), row.id);
                }
            }
            compare(Object.keys(seen).length, AppController.shortcuts.length);
            compare(Idx.shortcutItems(AppController.shortcuts).length, rows.length);
        }
        compare(KeyRules.groupOf("view.week"), "views");
        compare(KeyRules.groupOf("board.cursorDown"), "board");
        compare(KeyRules.groupOf("cal.today"), "calendar");
        compare(KeyRules.groupOf("notes.new"), "notes");
        compare(KeyRules.groupOf("palette.open"), "general");
    }

    function test_list_and_settings_search_share_modifier_prefixes() {
        const search = findChild(panel, "settings-keys-search");
        const catalog = Idx.shortcutItems(AppController.shortcuts);
        for (const q of ["Ctrl+Shift+", "Shift Ctrl", "⌘⇧", "Shift + Cmd +"]) {
            verify(!KeyRules.keyQueryMatches(q, ["Ctrl+Shift+Y"]));
            const hits = Idx.search(catalog, q);
            verify(hits.some(row => row.id === "shortcuts:key:task.copyLink"), q);
            verify(!hits.some(row => row.id === "shortcuts:key:palette.open"), q);
            search.text = q;
            tryVerify(() => panel.rows.some(row => row.id === "task.copyLink"));
            verify(!panel.rows.some(row => row.id === "palette.open"));
        }
    }

    function test_alternate_key_search_rebind_and_reset_preserve_primary() {
        const main = AppController.shortcutFor("palette.open");
        const original = AppController.shortcutFor("palette.open.alt");
        compare(original, "Ctrl+P");
        const search = findChild(panel, "settings-keys-search");
        search.text = "ctrl p";
        tryVerify(() => panel.rows.some(row => row.id === "palette.open"));
        compare(panel.rows.length, 1, "Ctrl+P does not match Ctrl+PgUp and Ctrl+PgDown");
        search.text = "⌘P";
        tryCompare(panel, "query", "⌘P");
        compare(panel.rows.length, 1);
        compare(panel.rows[0].id, "palette.open");
        start("palette.open.alt");
        keyClick(Qt.Key_Y, Qt.ControlModifier | Qt.ShiftModifier);
        compare(panel.conflictId, "task.copyLink");
        verify(panel.canReplace);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("palette.open.alt"), "Ctrl+Shift+Y");
        compare(AppController.shortcutFor("palette.open"), main);
        verify(!panel.capturing);
        search.text = "ctrl shift y";
        tryVerify(() => panel.rows.some(row => row.id === "palette.open"));
        const reset = findChild(panel, "hotkeys-reset-palette.open.alt");
        verify(reset.visible && reset.activeFocusOnTab);
        reset.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor("palette.open.alt"), original);
        compare(AppController.shortcutFor("palette.open"), main);
    }

    function test_vim_two_strokes_and_single_letter_confirmation() {
        AppController.keymapScheme = "vim";
        const id = "palette.open.alt";
        const before = AppController.shortcutFor(id);
        start(id);
        keyClick(Qt.Key_G);
        verify(panel.waitingForNext);
        compare(AppController.shortcutFor(id), before);
        keyClick(Qt.Key_9);
        if (panel.pending && panel.canReplace) keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor(id), "G, 9");
        verify(!panel.capturing);
        AppController.keymapScheme = "classic";
        start(id);
        keyClick(Qt.Key_Z);
        verify(panel.waitingForNext);
        keyClick(Qt.Key_Return);
        compare(AppController.shortcutFor(id), "Z");
    }
}
