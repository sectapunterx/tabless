// DatePickerPopup contract tests (smoke + public API).
//
// Covers the picked(date) signal contract, openAt() seeding/anchoring, the
// month-nav _step() year wrap, pointer selection and the _sameDay() comparator.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DatePickerPopup"
    when: windowShown
    visible: true
    width: 400
    height: 400

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    function test_direct_date_input_validates_and_picks() {
        const dp = make('import TodoCpp; DatePickerPopup { allowTyping: true }');
        compare(dp.typedDate("29.02.2027"), null);
        compare(Qt.formatDate(dp.typedDate("2028-02-29"), "dd.MM.yyyy"), "29.02.2028");
        let picked = "";
        dp.picked.connect(d => picked = Qt.formatDate(d, "yyyy-MM-dd"));
        dp.openAt(new Date(2027, 2, 15), host);
        tryVerify(() => dp.opened);
        keyClick(Qt.Key_2);
        keyClick(Qt.Key_3);
        keyClick(Qt.Key_Period);
        keyClick(Qt.Key_0);
        keyClick(Qt.Key_3);
        keyClick(Qt.Key_Period);
        keyClick(Qt.Key_2);
        keyClick(Qt.Key_0);
        keyClick(Qt.Key_2);
        keyClick(Qt.Key_7);
        keyClick(Qt.Key_Return);
        compare(picked, "2027-03-23");
        dp.close();
    }

    // Smoke: the popup instantiates standalone against the live module.
    function test_smoke_load() {
        make('import TodoCpp; DatePickerPopup { }');
    }

    function test_first_open_builds_one_grid_and_reuses_it_with_the_new_date() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        const grid = () => findChild(dp.contentItem, "date-picker-grid");
        verify(!grid() && !findChild(dp.contentItem, "calendar-date-entry"));
        dp._step(1);
        verify(!grid(), "date arithmetic alone does not need a grid");
        dp.openAt(new Date(2028, 1, 28), host);
        tryCompare(dp, "opened", true);
        const initial = grid();
        verify(!!initial);
        tryVerify(() => initial.height > 0 && initial.width > 0 && dp.width >= initial.width);
        keyClick(Qt.Key_Right);
        compare(dp.selected.getDate(), 29);
        keyClick(Qt.Key_Escape);
        tryCompare(dp, "visible", false);
        dp.openAt(new Date(2028, 2, 4), host);
        tryCompare(dp, "opened", true);
        verify(grid() === initial);
        const days = Array.from(initial.children).filter(item => item.date !== undefined);
        compare(days.length, dp._weeks * 7);
        const day = days.find(cell => cell.inMonth && cell.date.getDate() === 15);
        verify(!!day && day.width > 0 && day.height > 0);
        let picked = "";
        dp.picked.connect(d => picked = Qt.formatDate(d, "yyyy-MM-dd"));
        mouseClick(day);
        tryCompare(dp, "visible", false);
        compare(picked, "2028-03-15");
    }

    function test_direct_open_builds_the_grid_too() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        dp.open();
        tryCompare(dp, "opened", true);
        const grid = findChild(dp.contentItem, "date-picker-grid");
        verify(!!grid);
        tryVerify(() => grid.visible && grid.height > 0);
        dp.close();
    }

    function test_move_day_preserves_minutes_but_selecting_hour_sets_zero_minutes() {
        const dp = make('import TodoCpp; DatePickerPopup { withTimes: true }');
        let picked = "";
        dp.pickedAt.connect((d, timed) => picked = timed ? Qt.formatDateTime(d, "yyyy-MM-dd hh:mm") : "untimed");
        const source = new Date(2028, 0, 31, 14, 37);
        dp.openAt(source, host, true);
        tryCompare(dp, "opened", true);
        dp._step(1);
        compare(dp.selected.getDate(), 29);
        dp._step(1);
        compare(dp.selected.getDate(), 31);
        keyClick(Qt.Key_Return);
        compare(picked, "2028-03-31 14:37");
        tryCompare(dp, "visible", false);
        dp.openAt(source, host, true);
        tryCompare(dp, "opened", true);
        dp._pickHour(15);
        compare(picked, "2028-01-31 15:00");
    }

    function test_clamp_range_and_reject_pasted_suffix() {
        const dp = make('import TodoCpp; DatePickerPopup { allowTyping: true }');
        dp.minimumDate = new Date(2028, 2, 4);
        dp.maximumDate = new Date(2028, 2, 21);
        dp.openAt(new Date(2028, 0, 31), host);
        tryCompare(dp, "opened", true);
        compare(dp.selected.getDate(), 4);
        dp._moveDays(-7);
        compare(dp.selected.getDate(), 4);
        dp._step(1);
        compare(dp.selected.getDate(), 21);
        const field = findChild(dp.contentItem, "calendar-date-entry");
        field.forceActiveFocus();
        field.text = "2028-03-14+bad";
        keyClick(Qt.Key_Return);
        verify(dp.opened);
        compare(field.text, "2028-03-14+bad");
        dp.close();
    }

    // Signal contract: picked(date value) carries the exact calendar day.
    function test_picked_signal_contract() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        const target = new Date();
        target.setDate(target.getDate() + 420);
        target.setHours(0, 0, 0, 0);

        let got = null;
        dp.picked.connect(function(value) { got = value; });
        dp.picked(target);

        verify(got !== null, "picked did not deliver its argument");
        compare(got.getFullYear(), target.getFullYear());
        compare(got.getMonth(), target.getMonth());
        compare(got.getDate(), target.getDate());
    }

    // openAt(d, anchor): seeds selected + the visible month/year from d,
    // reparents to the anchor and opens. Closed again so the modal overlay
    // never leaks into other tests.
    function test_open_at_seeds_selection() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        const target = new Date();
        target.setDate(target.getDate() + 421);
        target.setHours(0, 0, 0, 0);

        dp.openAt(target, host);
        tryCompare(dp, "opened", true);

        verify(dp._sameDay(dp.selected, target), "selected must match the seeded date");
        compare(dp._month, target.getMonth());
        compare(dp._year, target.getFullYear());
        compare(dp.parent, host);

        dp.close();
        tryCompare(dp, "opened", false);
    }

    // openAt(null): falls back to today. Captured before/after the call so a
    // midnight rollover between the two clock reads cannot flake the test.
    function test_open_at_null_defaults_to_today() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        const before = new Date();
        dp.openAt(null, host);
        const after = new Date();

        verify(dp._sameDay(dp.selected, before) || dp._sameDay(dp.selected, after),
               "openAt(null) must seed today's date");
        compare(dp._month, dp.selected.getMonth());
        compare(dp._year, dp.selected.getFullYear());

        dp.close();
        tryCompare(dp, "opened", false);
    }

    // _step(delta): month nav wraps December → January (and back) with the
    // year carried across the boundary.
    function test_step_wraps_year_boundaries() {
        const dp = make('import TodoCpp; DatePickerPopup { }');

        dp._month = 11;  // December
        dp._year = 2027;
        dp._step(1);
        compare(dp._month, 0);
        compare(dp._year, 2028);

        dp._step(-1);
        compare(dp._month, 11);
        compare(dp._year, 2027);

        dp._step(1);
        dp._step(1);     // Jan → Feb, no wrap
        compare(dp._month, 1);
        compare(dp._year, 2028);
    }

    // _sameDay(a, b): calendar-day equality — ignores time-of-day, rejects
    // different days and null/undefined operands.
    function test_same_day_comparison() {
        const dp = make('import TodoCpp; DatePickerPopup { }');
        const day = new Date();
        day.setDate(day.getDate() + 422);
        day.setHours(9, 15, 0, 0);
        const sameDayLater = new Date(day);
        sameDayLater.setHours(23, 45, 0, 0);
        const nextDay = new Date(day);
        nextDay.setDate(nextDay.getDate() + 1);

        verify(dp._sameDay(day, sameDayLater), "same day, different times → true");
        verify(!dp._sameDay(day, nextDay), "different days → false");
        verify(!dp._sameDay(null, day), "null lhs → falsy");
        verify(!dp._sameDay(day, null), "null rhs → falsy");
    }

    // MonthGrid orders its columns by the locale's firstDayOfWeek. The popup
    // used to leave that at the host locale, so the same week could start on a
    // different day in this picker than in the view it was opened from — every
    // other calendar surface honours Theme.weekStart.
    function test_grid_locale_follows_week_start() {
        const saved = AppController.appSettingsJson;
        const dp = make('import TodoCpp; DatePickerPopup { }');

        AppController.appSettingsJson = JSON.stringify({ calendar: { weekStart: "sun" } });
        const sunFirst = dp._gridLocale.firstDayOfWeek;
        AppController.appSettingsJson = JSON.stringify({ calendar: { weekStart: "mon" } });
        const monFirst = dp._gridLocale.firstDayOfWeek;
        AppController.appSettingsJson = saved;

        compare(sunFirst, Locale.Sunday);
        compare(monFirst, Locale.Monday);
    }
}
