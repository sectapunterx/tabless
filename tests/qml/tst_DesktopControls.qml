// Component-level desktop interactions. No external URL, clipboard write or app exit.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DesktopControls"
    when: windowShown
    visible: true
    width: 540
    height: 360
    Item { id: host; anchors.fill: parent }

    function control(source) {
        const view = createTemporaryQmlObject("import QtQuick; import TodoCpp; " + source, host);
        verify(!!view, source);
        return view;
    }
    function child(view, name) {
        const item = findChild(view, name);
        verify(!!item, name);
        return item;
    }

    function test_combo_typing_then_arrows_uses_the_visible_result() {
        const box = control('AppComboBox { width: 175; x: 340; y: 306; model: ["New", "Ready", "Review", "Testing", "Released"] }');
        box.forceActiveFocus();
        box.typeAhead("t");
        tryCompare(box.popup, "opened", true);
        compare(box.typedIndex, 3);
        keyClick(Qt.Key_Up);
        compare(box.typedIndex, 2);
        keyClick(Qt.Key_Return);
        tryCompare(box.popup, "visible", false);
        compare(box.currentIndex, 2);
        box.typeAhead("r");
        tryCompare(box.popup, "opened", true);
        keyClick(Qt.Key_End);
        compare(box.typedIndex, 4);
        keyClick(Qt.Key_Escape);
        tryCompare(box.popup, "visible", false);
        compare(box.currentIndex, 2);
    }

    function test_combo_keeps_a_long_selected_project_distinguishable() {
        const box = control('AppComboBox { width: 130 }');
        const projects = Array.from({length: 80}, (_, i) => "api-" + i);
        projects[79] = "Payments / Merchant support / Integration";
        box.model = projects;
        box.currentIndex = 79;
        tryCompare(child(box, "combo-value"), "truncated", true);
        compare(box.ToolTip.text, projects[79]);
        box.popup.open();
        tryCompare(box.popup, "opened", true);
        tryVerify(() => box.popup.width > Theme.px(210));
        const list = box.popup.contentItem;
        list.positionViewAtIndex(79, ListView.Contain);
        tryVerify(() => !!list.itemAtIndex(79));
        const row = list.itemAtIndex(79);
        compare(row.ToolTip.text, projects[79]);
        compare(child(row, "combo-row-label").text, projects[79]);
        box.popup.close();
    }

    function test_shortcut_is_never_cut_in_the_middle() {
        const menu = control('AppMenu { width: Theme.px(164); AppMenuItem { objectName: "action"; text: "Copy key"; keyText: "Ctrl+Alt+Shift+F11" } }');
        menu.popup(host, 12, 12);
        tryCompare(menu, "opened", true);
        const row = child(menu, "action");
        const hint = child(row, "menu-row-hint");
        tryVerify(() => !hint.visible);
        verify(row.ToolTip.text.includes(row.keyText));
        verify(row.Accessible.description.includes(row.keyText));
        verify(!row.contentItem.children[1].truncated);
        menu.close();
    }

    function test_narrow_menu_keeps_command_note_and_shortcut_separate() {
        const menu = control('AppMenu { AppMenuItem { objectName: "action"; text: "Schedule in the calendar"; keyText: "Ctrl+Shift+P"; note: "The next available slot on a working day after the planned release" } }');
        menu.popup(host, tc.width - 1, tc.height - 1);
        tryCompare(menu, "opened", true);
        waitForPolish(menu.contentItem);
        const row = child(menu, "action");
        const label = row.contentItem.children[1];
        const shortcut = child(row, "menu-row-hint");
        const note = child(row, "menu-row-note");
        tryVerify(() => label.width > 0 && shortcut.width > 0 && note.width > 0);
        const end = label.mapToItem(row, label.width, 0).x;
        verify(end <= shortcut.x + 1);
        verify(note.y >= shortcut.y + shortcut.height - 1);
        verify(note.x + note.width <= row.width + 1);
        verify(shortcut.x + shortcut.width <= row.width + 1);
        verify(!label.truncated);
        const where = row.mapToItem(host, 0, 0);
        verify(where.x >= -1 && where.y >= -1);
        verify(where.x + row.width <= tc.width + 1 && where.y + row.height <= tc.height + 1);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_context_link_keeps_selection_text_and_checks_input_limit() {
        const field = control('DesktopField { width: 260; text: "see PAY-211 please" }');
        const menu = field.ContextMenu.menu;
        verify(!!menu);
        menu.taskLink = true;
        field.forceActiveFocus();
        field.select(4, 11);
        menu.open();
        tryCompare(menu, "opened", true);
        verify(!child(menu, "text-edit-paste-plain").visible);
        const link = child(menu, "text-edit-task-link");
        verify(link.enabled);
        link.triggered();
        compare(field.text, "see [[PAY-211 please");
        compare(field.cursorPosition, 13);
        menu.close();
        tryCompare(menu, "visible", false);
        field.maximumLength = field.length;
        field.selectAll();
        menu.open();
        tryCompare(menu, "opened", true);
        verify(!link.enabled);
        link.triggered();
        compare(field.text, "see [[PAY-211 please");
        menu.close();
    }

    function test_secret_field_does_not_offer_selection_or_report_actions() {
        const field = control('DesktopField { width: 260; echoMode: TextInput.Password; text: "test input" }');
        const menu = field.ContextMenu.menu;
        menu.taskLink = true;
        menu.canReport = true;
        menu.canShareReport = true;
        field.forceActiveFocus();
        field.selectAll();
        menu.open();
        tryCompare(menu, "opened", true);
        verify(!child(menu, "text-edit-copy").enabled);
        verify(!child(menu, "text-edit-cut").enabled);
        verify(!child(menu, "text-edit-copy-all").visible);
        verify(!child(menu, "text-edit-report").visible);
        verify(!child(menu, "text-edit-share-report").visible);
        verify(!child(menu, "text-edit-task-link").visible);
        menu.close();
    }

    function test_short_form_scrolls_to_the_focused_field_and_wraps_buttons() {
        const dialog = control('SmallDialog { width: 315; title: "Contact"; fact: "Test ".repeat(120); '
            + 'DialogField { label: "Date"; fieldName: "date" } '
            + 'buttons: [PillButton { objectName: "previous"; text: "Cancel and return" },'
            + 'PillButton { objectName: "next"; text: "Save this contact and open" }] }');
        dialog.open();
        tryCompare(dialog, "opened", true);
        const field = child(dialog, "date");
        const scroll = child(dialog, "small-dialog-scroll");
        const first = child(dialog, "previous");
        const second = child(dialog, "next");
        field.forceActiveFocus(Qt.TabFocusReason);
        // Focus may scroll the form before GridLayout positions the footer.
        tryVerify(() => first.height > 0 && second.y >= first.y + first.height);
        tryVerify(() => scroll.contentY > 0);
        const at = field.mapToItem(scroll, 0, 0);
        verify(at.y >= -1 && at.y + field.height <= scroll.height + 1, at.y + " / " + scroll.height);
        verify(dialog.height <= tc.height);
        first.forceActiveFocus(Qt.TabFocusReason);
        const footerTop = first.mapToItem(tc, 0, 0).y;
        const prior = scroll.contentY;
        keyClick(Qt.Key_PageUp);
        tryVerify(() => scroll.contentY < prior);
        verify(first.activeFocus);
        compare(first.mapToItem(tc, 0, 0).y, footerTop);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => scroll.contentY > 0);
        verify(first.activeFocus);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
    }

    function test_protocol_confirmation_defaults_to_cancel_and_cannot_switch_target() {
        const dialog = control("LinkConfirmDialog {}");
        const first = "example-test://host.example.invalid/app/" + "section/".repeat(74);
        dialog.openLink(first);
        tryCompare(dialog, "opened", true);
        tryCompare(child(dialog, "mdLinkConfirmCancel"), "activeFocus", true);
        compare(child(dialog, "mdLinkAddress").text, first);
        verify(dialog.height <= tc.height);
        dialog.openLink("https://example.invalid/another");
        compare(dialog.link, first);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        dialog.openLink("https://example.invalid/review");
        tryCompare(dialog, "opened", true);
        tryCompare(child(dialog, "mdLinkConfirmOpen"), "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
    }

    function test_exit_without_saving_requires_a_second_decision() {
        const popup = control("ExitGuard { failed: true }");
        let exited = 0;
        popup.proceed.connect(() => exited++);
        popup.open();
        tryCompare(popup, "opened", true);
        const discard = child(popup, "exit-discard");
        discard.clicked();
        discard.clicked();
        compare(exited, 0);
        verify(popup.opened);
        verify(popup.armedAt > 0);
        keyClick(Qt.Key_Escape);
        tryCompare(popup, "visible", false);
        compare(popup.armedAt, 0);
        compare(exited, 0);
    }

    function test_busy_button_keeps_focus_without_duplicate_activation() {
        const button = control('ActionButton {text: "Update"; busyText: "Working"}');
        let activations = 0;
        button.activated.connect(() => activations++);
        button.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Space);
        compare(activations, 1);
        button.busy = true;
        keyClick(Qt.Key_Return);
        compare(activations, 1);
        verify(button.activeFocus);
        compare(button.shownText, "Working");
    }

    function test_switch_follows_space_and_honours_disabled_state() {
        const toggle = control('AppSwitch { text: "Enable updates"; width: 240 }');
        const knob = child(toggle, "switch-knob");
        toggle.forceActiveFocus(Qt.TabFocusReason);
        const before = knob.x;
        keyClick(Qt.Key_Space);
        tryCompare(toggle, "checked", true);
        tryVerify(() => knob.x > before);
        toggle.enabled = false;
        mouseClick(toggle, toggle.width / 2, toggle.height / 2);
        compare(toggle.checked, true);
    }

    function test_scroll_hints_follow_both_ends_and_fit_a_short_viewport() {
        const view = control('Flickable { width: 200; height: 45; contentHeight: 360; '
            + 'id: list; ScrollFade { objectName: "fade"; flick: list; width: 200; height: 45 } }');
        const fade = child(view, "fade");
        compare(fade.moreAbove, false);
        verify(fade.moreBelow);
        view.contentY = 60;
        verify(fade.moreAbove && fade.moreBelow);
        verify(child(fade, "scroll-fade-top").height <= 15);
        view.contentY = view.contentHeight - view.height;
        compare(fade.moreBelow, false);
    }

    function test_scrollbar_cue_ignores_fractional_layout_rounding() {
        const bar = control('ThinScrollBar { width: 16; height: 200; size: 0.999; cue: true }');
        compare(bar.overflowing, false);
        bar.size = 0.96;
        compare(bar.overflowing, true);
        bar.size = 1;
        compare(bar.overflowing, false);
    }

    function test_resizing_a_panel_preserves_shadow_items() {
        const panel = control('Item { width: 180; height: 110; ElevationShadow { objectName: "shadow"; depth: 3 } }');
        const shadow = child(panel, "shadow");
        const ring = Array.from(shadow.children).find(item => item.index === 0);
        verify(!!ring);
        panel.width = 255;
        panel.height = 123;
        tryCompare(ring, "width", 257);
        compare(ring.height, 125);
        verify(Array.from(shadow.children).includes(ring));
    }
}
