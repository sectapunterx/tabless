// Storage banner, "Reset all settings" and "Start fresh" (audit PLAT-1/4/5,
// UX-5, UX-6).
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "StorageSafety"
    when: windowShown
    visible: true
    width: 900
    height: 600

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""

    function init() { savedSettings = AppController.appSettingsJson; }
    function cleanup() { AppController.appSettingsJson = savedSettings; }

    function test_exit_guard_cannot_discard_for_an_update_and_escape_keeps_work() {
        const popup = createTemporaryQmlObject('import TodoCpp; ExitGuard {}', host);
        const ended = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "proceed" }', host);
        ended.target = popup;
        popup.open();
        popup.waiting = true;
        popup.installing = true;
        popup.finish(false, true);
        tryVerify(() => popup.opened);
        verify(!findChild(popup, "exit-discard").visible);
        verify(findChild(popup, "exit-export").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !popup.visible);
        compare(ended.count, 0);
        popup.start(false);
        tryCompare(ended, "count", 1);
        verify(!popup.failed);
    }

    function test_reload_requires_a_current_copy_and_focus_defaults_to_cancel() {
        const banner = createTemporaryQmlObject('import TodoCpp; StorageBanner { width: Theme.px(330) }', host);
        banner.state_ = "unreadable";
        banner.recovery = { busy: false, edited: true, key: "", path: "" };
        const copy = findChild(banner, "storage-banner-copy");
        const retry = findChild(banner, "storage-banner-retry");
        tryVerify(() => copy.visible && copy.enabled && !retry.visible);
        banner.recovery = { busy: true, edited: true, key: "", path: "" };
        verify(!copy.enabled && !retry.visible);
        banner.recovery = { busy: false, edited: true, key: "review", path: "C:/backup/" + "work".repeat(90) + ".json" };
        tryVerify(() => !copy.visible && retry.visible && retry.enabled && retry.width > 0);
        const confirm = findChild(banner, "storage-reload-confirmation");
        verify(confirm !== null);
        retry.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Space);
        tryVerify(() => confirm.opened);
        const cancel = findChild(confirm.contentItem, "storage-reload-cancel");
        const accept = findChild(confirm.contentItem, "storage-reload-accept");
        tryVerify(() => cancel.activeFocus && accept.enabled);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !confirm.visible && retry.activeFocus);
        mouseClick(retry);
        tryVerify(() => confirm.opened);
        banner.recovery = { busy: false, edited: true, key: "review", path: "C:/backup/another-profile.json" };
        tryVerify(() => !confirm.visible && retry.visible && !accept.enabled);
        mouseClick(retry);
        tryVerify(() => confirm.opened);
        banner.recovery = { busy: false, edited: true, key: "", path: "" };
        tryVerify(() => !confirm.visible && copy.visible && !accept.enabled && !retry.visible);
        banner.state_ = "tooNew";
        verify(copy.visible && !retry.visible);
        compare(AppController.storageState, "ok");
    }

    function test_short_exit_dialog_keeps_all_four_choices_visible() {
        const previous = AppController.language;
        const win = createTemporaryQmlObject('import QtQuick; Window { width: 375; height: 345; visible: true }', host);
        try {
            AppController.language = "ru";
            const settings = JSON.parse(AppController.appSettingsJson || "{}");
            settings.appearance = Object.assign({}, settings.appearance || {}, { uiScale: 1.5 });
            AppController.appSettingsJson = JSON.stringify(settings);
            const popup = createTemporaryQmlObject('import TodoCpp; ExitGuard {}', win.contentItem);
            popup.open();
            popup.waiting = true;
            popup.finish(false, true);
            tryVerify(() => popup.opened);
            const fits = name => {
                const button = findChild(popup.contentItem, name);
                const start = button.mapToItem(win.contentItem, 0, 0);
                return button.visible && button.width > 0 && start.x >= 0 && start.y >= 0
                    && start.x + button.width <= win.width + 1 && start.y + button.height <= win.height + 1;
            };
            for (const name of ["exit-try-again", "exit-stay", "exit-export", "exit-discard"])
                tryVerify(() => fits(name), 1000, name);
            const discard = findChild(popup.contentItem, "exit-discard");
            mouseClick(discard);
            verify(popup.armedAt > 0);
            tryVerify(() => fits("exit-discard"));
            mouseClick(findChild(popup.contentItem, "exit-stay"));
            tryVerify(() => !popup.visible && !popup.armedAt);
        } finally {
            AppController.language = previous;
            win.close();
        }
    }

    function test_exit_from_read_only_offers_copy_instead_of_impossible_retry() {
        const popup = createTemporaryQmlObject('import TodoCpp; ExitGuard {}', host);
        popup.recovery = { busy: false, edited: true, key: "", path: "" };
        const done = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "proceed" }', host);
        done.target = popup;
        popup.open();
        popup.waiting = true;
        popup.finish(false, true);
        tryVerify(() => popup.opened);
        tryVerify(() => findChild(popup, "exit-stay").activeFocus);
        verify(!findChild(popup, "exit-try-again").visible);
        verify(findChild(popup, "exit-export").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !popup.visible);
        compare(done.count, 0);
    }

    function test_narrow_write_failure_places_save_below_the_message() {
        const banner = createTemporaryQmlObject('import TodoCpp; StorageBanner { width: Theme.px(300) }', host);
        banner.state_ = "writeFailed";
        banner.reason = "PathWithoutSeparators".repeat(8);
        const title = findChild(banner, "storage-banner-title");
        const detail = findChild(banner, "storage-banner-text");
        const copy = findChild(banner, "storage-banner-copy");
        tryVerify(() => copy.visible && copy.width > 0 && title.height > 0 && detail.height > 0);
        tryVerify(() => title.paintedWidth <= title.width + 2 && detail.mapToItem(copy, 0, detail.height).y <= -1);
        verify(copy.mapToItem(banner, copy.width, copy.height).x <= banner.width);
        verify(copy.mapToItem(banner, copy.width, copy.height).y <= banner.height);
    }

    // A healthy profile shows no banner and takes no space.
    function test_banner_hidden_while_storage_is_ok() {
        compare(AppController.storageState, "ok");
        const b = createTemporaryQmlObject('import TodoCpp; StorageBanner { width: 600 }', host);
        verify(b !== null);
        compare(b.visible, false);
        compare(b.implicitHeight, 0);
    }

    // UX-5: preferences reset onto the new-install look; connections, repos,
    // own themes and layout survive; the toast's Undo puts everything back.
    function test_reset_keeps_state_and_lands_on_new_install_theme() {
        const before = {
            appearance: { darkPreset: "heap-dark", contrast: "normal", customThemes: [{ id: "mine" }] },
            notifications: { quietHours: false },
            integrations: { jira: { baseUrl: "https://jira.example" } },
            git: { watchedRepos: ["C:/src/heap"], autoMoveToInProgress: false },
            window: { x: 1, y: 2, width: 1300, height: 800, maximized: false },
            system: { closeToTray: "tray" }
        };
        AppController.appSettingsJson = JSON.stringify(before);
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "settingsReset" }', host);
        spy.target = AppController;

        AppController.resetSettingsToDefaults();
        compare(spy.count, 1);
        const after = JSON.parse(AppController.appSettingsJson);
        compare(after.appearance.darkPreset, "heap-ink");
        compare(after.appearance.contrast, "normal");
        compare(after.appearance.customThemes.length, 1);
        compare(after.notifications, undefined);
        compare(after.integrations.jira.baseUrl, "https://jira.example");
        compare(after.git.watchedRepos[0], "C:/src/heap");
        compare(after.git.autoMoveToInProgress, undefined);
        compare(after.window.width, 1300);
        compare(after.system.closeToTray, "tray");

        AppController.undoSettingsReset();
        compare(JSON.parse(AppController.appSettingsJson).appearance.darkPreset, "heap-dark");
    }

    // UX-5: the reset row asks twice, like the rows next to it.
    function test_danger_row_needs_a_second_click() {
        const row = createTemporaryQmlObject(
            'import TodoCpp; SettingsDangerRow { label: "t"; buttonText: "Reset all"; width: 500 }', host);
        verify(row !== null);
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "triggered" }', host);
        spy.target = row;
        const button = findChild(row, "danger-row-button");
        verify(button !== null);
        mouseClick(button);
        compare(spy.count, 0);
        verify(row.armed);
        mouseClick(button);
        compare(spy.count, 0, "a double-click committed (IDIOT-SHELL-5)");
        wait(650);
        mouseClick(button);
        compare(spy.count, 1);
        verify(!row.armed);
    }

}
