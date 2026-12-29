// Restore an actual Window, including the transitions through the taskbar
// and tray. Tests for arbitrary monitor arrangements live in test_daily_driver.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "WindowPlacement"
    when: windowShown
    property string original: ""
    property var win: null

    function initTestCase() {
        tc.original = AppController.appSettingsJson;
    }
    function cleanup() {
        if (tc.win) {
            tc.win.destroy();
            tc.win = null;
            wait(0);
        }
        AppController.appSettingsJson = tc.original;
    }

    function checkFits(w, area) {
        verify(w.width <= area.width && w.height <= area.height);
        verify(w.x >= area.x && w.y >= area.y, w.x + ", " + w.y);
        verify(w.x + w.width <= area.x + area.width, w.x + " + " + w.width + " > " + area.width);
        verify(w.y + w.height <= area.y + area.height, w.y + " + " + w.height + " > " + area.height);
    }

    function test_main_restores_and_never_saves_the_minimized_frame() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        AppController.appSettingsJson = JSON.stringify({
            window: { x: -50, y: -780, width: 2200, height: 1010, maximized: false }
        });
        tc.win = comp.createObject(null);
        const w = tc.win;
        verify(w);
        tryCompare(w, "visibility", Window.Windowed);
        const area = WindowPlacement.workArea(w);
        checkFits(w, area);
        verify(w.width >= w.minimumWidth && w.height >= w.minimumHeight);
        w.width = Math.min(621, w.width - 30);
        w.height = Math.min(581, w.height - 30);
        w._saveGeometry();
        const restored = w._settingsObject().window;
        verify(!restored.maximized);
        compare(restored.width, w.width);
        compare(restored.height, w.height);

        w.showMaximized();
        tryCompare(w, "visibility", Window.Maximized);
        const expected = Object.assign({}, restored, { maximized: true });
        compare(w._settingsObject().window, expected);
        w.showMinimized();
        tryCompare(w, "visibility", Window.Minimized);
        wait(480);
        compare(w._settingsObject().window, expected);
        w.hide();
        w._saveGeometry();
        compare(w._settingsObject().window, expected);
        w._summon();
        tryCompare(w, "visibility", Window.Maximized);
        w.showNormal();
        tryCompare(w, "visibility", Window.Windowed);
        tryVerify(() => !w._settingsObject().window.maximized);
    }

    function makeHost() {
        // Quick Test owns a QQuickView. The actual tools are summoned
        // from an ApplicationWindow, including when it is hidden in the tray.
        return createTemporaryQmlObject("import QtQuick.Controls; ApplicationWindow {}", tc);
    }

    function test_large_display_scaling_does_not_force_an_unusable_minimum() {
        const w = makeHost();
        const area = WindowPlacement.workArea(w);
        w.minimumHeight = area.height + 30;
        w.minimumWidth = area.width + 20;
        WindowPlacement.restore(w, {});
        checkFits(w, area);
        verify(w.width >= w.minimumWidth && w.height >= w.minimumHeight);
    }

    function test_tools_share_the_host_screen_and_fit_at_large_zoom() {
        const host = makeHost();
        verify(host);
        const area = WindowPlacement.workArea(host);
        for (const type of ["CaptureWindow", "CompanionWindow", "FocusPillWindow"]) {
            const tool = createTemporaryQmlObject("import TodoCpp; " + type + " {}", tc);
            tool.hostWindow = host;
            tool.preferredWidth = area.width + 75;
            tool.preferredHeight = area.height + 200;
            tool.positionForHost(0.18, 14);
            compare(tool.width, area.width);
            compare(tool.height, area.height);
            checkFits(tool, area);
            tool.preferredWidth = 350;
            tool.preferredHeight = 200;
            tool.positionForHost(0.18, 0);
            compare(tool.x, area.x + Math.round((area.width - tool.width) / 2));
            checkFits(tool, area);
        }
    }

    function test_visible_pill_at_the_bottom_right_can_expand() {
        const tool = createTemporaryQmlObject("import TodoCpp; FocusPillWindow {}", tc);
        tool.hostWindow = makeHost();
        const area = WindowPlacement.workArea(tool.hostWindow);
        tool.preferredWidth = 250;
        tool.preferredHeight = 42;
        tool.showNearTop();
        tryVerify(() => tool.visible);
        tool.x = area.x + area.width - tool.width;
        tool.y = area.y + area.height - tool.height;
        tool.preferredWidth = 430;
        tool.preferredHeight = 169;
        tryCompare(tool, "width", Math.min(430, area.width));
        tryCompare(tool, "height", Math.min(169, area.height));
        // A native resize delivers the repositioning signals on the next turn.
        tryCompare(tool, "x", area.x + area.width - tool.width);
        tryCompare(tool, "y", area.y + area.height - tool.height);
        checkFits(tool, area);
        tool.hide();
    }

    function test_companion_keeps_the_focused_input_inside_a_short_work_area() {
        const tool = createTemporaryQmlObject("import TodoCpp; CompanionWindow {}", tc);
        tool.hostWindow = makeHost();
        tool.preferredHeight = 140;
        tool.summon();
        tryVerify(() => tool.visible);
        const field = findChild(tool.contentItem, "companion-quick-input");
        verify(field);
        const scroll = findChild(tool.contentItem, "companion-scroll");
        verify(scroll);
        tryVerify(() => scroll.contentHeight > scroll.height);
        tryVerify(() => field.activeFocus);
        tryVerify(() => {
            const y = field.mapToItem(scroll, 0, 0).y;
            return y >= 0 && y + field.height <= scroll.height;
        });
        tool.hide();
    }
}
