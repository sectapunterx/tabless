// The first task can receive focus even when the date header has left only
// a few pixels for the form. Exercise the real layout at both window sizes.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    name: "FirstRunLayout"
    when: windowShown
    visible: true

    Component {
        id: firstWindow
        Window {
            width: 1280
            height: 800
            visible: true
            TodayView { anchors.fill: parent }
        }
    }

    function test_first_line_is_on_screen_after_resizing() {
        const win = createTemporaryObject(firstWindow, null);
        verify(win !== null);
        const view = findChild(win, "today-view");
        const scroll = findChild(win, "first-run-scroll");
        const input = findChild(win, "first-run-input");
        tryVerify(() => view.firstRun && scroll.visible && input.visible);
        view.focusView();
        for (const [w, h] of [[1280, 800], [790, 550], [1440, 900]]) {
            win.width = w;
            win.height = h;
            tryCompare(view, "width", w);
            tryCompare(view, "height", h);
            tryCompare(view, "stacked", Theme.compactAt(w));
            tryVerify(() => {
                const p = input.mapToItem(scroll, 0, 0);
                return input.height > 0 && input.width > 0
                    && scroll.height >= view.height / 2
                    && p.y >= 0 && p.y + input.height <= scroll.height;
            }, 2000, "The first task field is clipped at " + w + "x" + h);
        }
    }
}
