import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "LocalCalendarDay"
    visible: true
    when: windowShown
    width: 760
    height: 700

    Item { id: host; anchors.fill: parent }
    property var added: []
    property date savedDay

    function initTestCase() {
        tc.savedDay = AppController.selectedDate;
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
    }

    function cleanup() {
        AppController.selectedDate = tc.savedDay;
        for (const id of tc.added) AppController.deleteTask(id);
        tc.added = [];
        AppController.clearPendingUndo();
    }

    function day(value) {
        const d = new Date(value);
        return [d.getFullYear(), d.getMonth() + 1, d.getDate()].join("-");
    }

    function test_today_is_the_system_day() {
        compare(day(AppController.today), day(new Date()));
        AppController.selectedDate = AppController.today;
        compare(day(AppController.selectedDate), day(new Date()));
    }

    function test_open_then_save_on_the_selected_local_day_data() {
        return [{ tag: "new year", date: new Date(2027, 0, 1) },
                { tag: "spring clock change", date: new Date(2027, 2, 14) },
                { tag: "autumn clock change", date: new Date(2027, 10, 7) }];
    }

    function test_open_then_save_on_the_selected_local_day(data) {
        AppController.selectedDate = data.date;
        const view = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        tryCompare(view, "visible", true);
        compare(day(view.day), day(data.date));
        const field = findChild(view, "today-inline-add");
        verify(!!field);
        view.firstTaskCreated.connect(id => tc.added.push(id));
        field.forceActiveFocus();
        tryCompare(field, "activeFocus", true);
        field.text = "Review the schema";
        keyClick(Qt.Key_Return);
        tryVerify(() => tc.added.length === 1);
        const task = AppController.taskById(tc.added[0]);
        compare(day(task.scheduledAt), day(data.date));
        verify(!task.scheduledHasTime);
    }
}
