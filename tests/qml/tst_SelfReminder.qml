// A reminder to self said in a capture line (dogfood 2026-10-22): quick
// capture and the Ctrl N editor read "напомни мне …", say what Enter makes,
// offer the times when none was said, and Today lists the reminders with a
// bell. Keyboard only, and the wrong keys too: Enter spam, Esc mid-choice,
// digits typed into the title.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SelfReminder"
    when: windowShown
    visible: true
    width: 1200
    height: 800

    Item { id: host; anchors.fill: parent }
    property var made: []
    property date savedDate

    function initTestCase() {
        tc.savedDate = AppController.selectedDate;
        AppController.markWelcomeSeen();
        // The test profile outlives the run: a crashed run's reminders.
        for (const r of AppController.todayData(AppController.today).reminders || [])
            if (/selfrem|купить 2/.test(String(r.title))) AppController.deleteTask(r.id);
    }
    function cleanup() {
        for (const id of tc.made) AppController.deleteTask(id);
        tc.made = [];
        AppController.clearPendingUndo();
        AppController.selectedDate = tc.savedDate;
    }

    function openCapture() {
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { }', host);
        qc.open();
        tryVerify(() => qc.opened);
        findChild(qc, "qc-input").forceActiveFocus();
        return qc;
    }
    function spyOn(qc) {
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "captured" }', host);
        spy.target = qc;
        return spy;
    }
    function type(qc, text) {
        const input = findChild(qc, "qc-input");
        input.text = text;
        input.cursorPosition = text.length;
        qc._refreshPreview();
        return input;
    }
    function valid(d) { return !!(d && d.getTime && !isNaN(d.getTime())); }
    function madeTask(spy, i) {
        const id = String(spy.signalArguments[i][2]);
        tc.made.push(id);
        return AppController.taskById(id);
    }

    function test_a_reminder_to_write_can_be_kept_in_people_at_the_selected_time() {
        const qc = openCapture();
        const spy = spyOn(qc);
        const before = AppController.people.rowCount();
        const tasks = AppController.tasks.rowCount();
        type(qc, "напомни написать @qctester про миграцию завтра в 15:00");
        const mode = findChild(qc, "qc-contact-mode");
        tryVerify(() => mode.visible);
        verify(!qc._asPing);
        mode.clicked();
        verify(qc._asPing);
        qc._submitFromKey(false);
        tryCompare(spy, "count", 1);
        verify(spy.signalArguments[0][0].includes(I18n.fmtTime(new Date(2026, 11, 25, 15, 0))));
        compare(AppController.tasks.rowCount(), tasks);
        compare(AppController.people.rowCount(), before + 1);
        AppController.undo();
        compare(AppController.people.rowCount(), before);
    }

    // Match the Text item's renderer and fractional DPI when measuring the word.
    Text { id: reminderWord; visible: false; textFormat: Text.PlainText; text: I18n.t("self.chip") }
    function checkReminderLayout(qc, rc, timed) {
        const label = findChild(rc, "reminder-chip-text");
        const chip = findChild(rc, "reminder-chip");
        const reading = findChild(qc, "qc-reading");
        tryVerify(() => label.visible && label.width > 0 && label.height > 0 && reading.height > 0);
        reminderWord.font = label.font;
        reminderWord.renderType = label.renderType;
        verify(label.text.includes(reminderWord.text));
        if (timed) verify(label.text.includes(rc.whenText(rc.info.at)));
        tryVerify(() => reminderWord.implicitWidth > 0 && label.width + 1 >= reminderWord.implicitWidth
            && !label.truncated && label.lineCount <= 2
            && label.height <= Math.ceil(reminderWord.implicitHeight * 2.2));
        if (qc.width >= Theme.px(500)) {
            tryVerify(() => label.width + 1 >= label.implicitWidth && label.lineCount === 1,
                1000, "the whole reminder label and time fit on a single line");
        }
        const origin = chip.mapToItem(reading, 0, 0);
        verify(origin.x >= 0 && origin.x + chip.width <= reading.width + 1);
        verify(origin.y >= -1 && origin.y + chip.height <= reading.height + 1);
        if (!timed) {
            for (const option of rc.options) {
                const button = findChild(rc, "reminder-opt-" + option.key);
                tryVerify(() => button && button.visible && button.enabled && button.width > 0 && button.height > 0);
                const top = button.mapToItem(reading, 0, 0);
                verify(top.x >= 0 && top.x + button.width <= reading.width + 1, option.key + " within capture");
                verify(top.y >= -1 && top.y + button.height <= reading.height + 1, option.key + " visible without scrolling");
            }
        }
    }

    function test_timed_preview_and_time_choices_fit_the_capture_window() {
        const qc = openCapture();
        const rc = findChild(qc, "reminder-capture");
        try {
            type(qc, "Напомни проверить повторную оплату selfrem через 45 минут");
            tryVerify(() => rc.active && rc.info.timed);
            checkReminderLayout(qc, rc, true);
            type(qc, "напомни проверить повторную оплату selfrem");
            tryVerify(() => rc.active && rc.asking);
            checkReminderLayout(qc, rc, false);
        } finally {
            findChild(qc, "qc-input").clear();
            qc.close();
        }
    }

    function test_a_time_said_shows_the_chip_and_enter_makes_the_reminder() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "напомни мне позвонить в банк selfrem завтра в 15:00");
        const rc = findChild(qc, "reminder-capture");
        verify(rc.visible, "no reminder preview");
        verify(!findChild(qc, "qc-chips").visible, "the task chips speak over the reminder");
        const chip = findChild(rc, "reminder-chip-text").text;
        verify(chip.indexOf(I18n.t("self.chip")) === 0, chip);
        verify(chip.indexOf("15:00") > 0, chip);
        verify(!findChild(rc, "reminder-options").visible, "a time was said: nothing to ask");
        compare(findChild(rc, "reminder-title").text, I18n.t("quick.quote").arg("позвонить в банк selfrem"));
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const t = madeTask(spy, 0);
        compare(t.title, "позвонить в банк selfrem");
        verify(t.reminder, "not flagged as a reminder");
        const at = new Date(t.remindAt);
        compare(at.getHours(), 15);
        verify(!valid(t.scheduledAt), "the time is the reminder's, not a plan");
        verify(!qc.opened, "Enter closes the capture");
    }

    function test_no_time_offers_the_choices_and_enter_takes_the_first() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "напомни мне ответить Антону selfrem");
        const rc = findChild(qc, "reminder-capture");
        verify(findChild(rc, "reminder-options").visible, "no choices");
        const first = rc.options[0];
        verify(first.key === "hour" || first.key === "nextDay", first.key);
        compare(rc.options[rc.options.length - 1].key, "none");
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const t = madeTask(spy, 0);
        verify(t.reminder);
        compare(new Date(t.remindAt).getTime(), first.at.getTime(), "Enter did not take the default");
    }

    // Outside Tabless the global shortcut reaches Main via this signal.
    // Exercise its standalone window and the live preview, without forcing a parse.
    function test_global_capture_bare_russian_reminder() {
        compare(AppController.defaultShortcutFor("quick-capture"), "Ctrl+Shift+Space");
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        const win = createTemporaryObject(comp, null, { visible: false });
        AppController.quickCaptureRequested();
        const cw = findChild(win, "capture-window");
        verify(cw && cw.visible && !win.visible, "expected the standalone capture window only");
        const spy = spyOn(cw);
        const qc = cw.taskPopup;
        verify(!!qc);
        const input = findChild(qc, "qc-input");
        tryVerify(() => qc.opened && input.activeFocus);
        input.text = "напомни сделать что-то";
        const rc = findChild(qc, "reminder-capture");
        tryVerify(() => findChild(rc, "reminder-options").visible);
        verify(findChild(rc, "reminder-opt-hour").visible);
        // Exactly an hour before work, these two times coincide. The
        // global shortcut uses the real clock, so check the actual choices.
        for (const option of rc.options) {
            const chip = findChild(rc, "reminder-opt-" + option.key);
            verify(chip && chip.visible, "missing " + option.key);
        }
        keyClick(Qt.Key_Return);
        tryCompare(spy, "count", 1);
        const task = madeTask(spy, 0);
        compare(task.title, "сделать что-то");
        verify(task.reminder && valid(task.remindAt));
        tryVerify(() => !cw.visible);
        tc.Window.window.requestActivate();
    }

    function test_work_start_coinciding_with_one_hour_is_shown_once() {
        const qc = openCapture();
        const input = type(qc, "напомни сделать что-то selfrem");
        const rc = findChild(qc, "reminder-capture");
        const start = AppController.workdayStart;
        // Tuesday, one minute before, exactly at, and one minute after the boundary.
        for (const delta of [-1, 0, 1]) {
            rc.refresh(new Date(2026, 9, 20, start - 1, delta, 30));
            const hour = findChild(rc, "reminder-opt-hour");
            verify(hour && hour.visible);
            const next = findChild(rc, "reminder-opt-nextDay");
            compare(!!(next && next.visible), delta !== 0);
            compare(rc.choiceKey(), delta < 0 ? "nextDay" : "hour");
            const dates = rc.options.filter(o => o.key !== "none").map(o => o.at.getTime());
            compare(new Set(dates).size, dates.length);
        }
        input.clear();
        qc.close();
    }

    // Digits in the title are the title's: the row takes them only after ↓.
    function test_digits_are_text_until_the_row_is_entered() {
        const qc = openCapture();
        const spy = spyOn(qc);
        const input = type(qc, "напомни мне selfrem купить 2 ");
        const rc = findChild(qc, "reminder-capture");
        keyClick(Qt.Key_1);
        compare(spy.count, 0, "a digit in the title picked a time");
        verify(input.text.endsWith("2 1"), input.text);
        verify(!rc.choosing);
        // ↓ into the row; Esc goes back to the line and keeps the popup.
        keyClick(Qt.Key_Down);
        verify(rc.choosing, "↓ did not enter the row");
        keyClick(Qt.Key_Escape);
        verify(!rc.choosing, "Esc mid-choice did not go back");
        verify(qc.opened, "Esc mid-choice closed the capture");
        // Typing in the row goes back to the line, the letter included.
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_A);
        verify(!rc.choosing);
        verify(input.text.endsWith("1a"), input.text);
        // The last digit is "no time": no notification, still in Today.
        keyClick(Qt.Key_Down);
        const last = rc.options.length - 1;
        keyClick(Qt.Key_0 + last);
        tryVerify(() => spy.count === 1);
        const t = madeTask(spy, 0);
        verify(t.reminder);
        verify(!valid(t.remindAt), "\"no time\" got a time");
    }

    function test_reminder_selection_does_not_eat_text_navigation_or_a_missing_choice() {
        const qc = openCapture();
        const input = type(qc, "напомни мне selfrem проверить статус");
        const rc = findChild(qc, "reminder-capture");
        try {
            keyClick(Qt.Key_Down);
            verify(rc.choosing);
            keyClick(Qt.Key_9);
            verify(!rc.choosing && input.text.endsWith("9"));
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Left, Qt.ShiftModifier);
            compare(input.selectedText, "9");
            verify(!rc.choosing && qc.opened);
        } finally {
            input.clear();
            qc.close();
        }
    }

    function test_arrows_and_enter_pick_in_the_row() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "remind me to stretch selfrem");
        const rc = findChild(qc, "reminder-capture");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Right);
        compare(rc.choiceIndex, 1);
        const pick = rc.options[1];
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const t = madeTask(spy, 0);
        compare(t.title, "stretch selfrem");
        compare(new Date(t.remindAt).getTime(), pick.at.getTime());
    }

    function test_waking_from_sleep_rechecks_the_moment_even_when_the_selected_key_is_unchanged() {
        const qc = openCapture();
        const rc = findChild(qc, "reminder-capture");
        type(qc, "remind me to call selfrem");
        const morning = new Date(2026, 9, 20, 10, 0);
        const later = new Date(2026, 9, 20, 14, 0);
        rc.refresh(morning);
        rc.restoreChoice("hour");
        compare(rc.choiceKey(), "hour");
        verify(rc.confirmPreview());
        rc.refresh(later);
        rc.refresh(later); // a separate popup refresh must not clear the warning
        compare(rc.choiceKey(), "hour");
        verify(!rc.confirmPreview());
        verify(rc.confirmPreview());
        compare(rc.draft().remindAt.getHours(), 15);
        type(qc, "напомни мне позвонить selfrem завтра в 09:00");
        rc.refresh(morning);
        verify(rc.info.timed);
        rc.confirmPreview();
        rc.refresh(new Date(2026, 9, 21, 10, 0));
        verify(!rc.confirmPreview());
        verify(rc.confirmPreview());
        compare(rc.draft().remindAt.getDate(), 22);
        findChild(qc, "qc-input").clear();
        qc.close();
    }

    function test_tab_keeps_type_and_explicit_toggle_is_reversible() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "напомни Антону про ревью selfrem");
        const rc = findChild(qc, "reminder-capture");
        verify(rc.visible);
        keyClick(Qt.Key_Tab);
        verify(rc.active, "Tab changed the capture type");
        verify(qc.opened, "Tab left the capture");
        const toggle = findChild(rc, "reminder-type");
        const clicks = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "clicked" }', host);
        clicks.target = toggle;
        // The centered popup changes height when the options row disappears.
        // Use the rendered coordinates of the button after each layout pass.
        for (let i = 1; i <= 3; ++i) {
            tryVerify(() => toggle.visible && toggle.enabled && toggle.width > 0 && toggle.height > 0);
            waitForRendering(toggle);
            mouseClick(toggle);
            tryCompare(clicks, "count", i);
            compare(rc.dismissed, i % 2 !== 0);
            compare(rc.active, i % 2 === 0);
        }
        findChild(qc, "qc-input").forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const t = madeTask(spy, 0);
        verify(!t.reminder, "Tab still made a reminder");
        verify(t.title.indexOf("напомни") === 0, "the phrase left the title: " + t.title);
    }

    function test_dismissed_reminder_and_chip_corrections_survive_esc() {
        const qc = openCapture();
        const raw = "remind me selfrem check tomorrow";
        type(qc, raw);
        const rc = findChild(qc, "reminder-capture");
        const toggle = findChild(rc, "reminder-type");
        waitForRendering(toggle);
        mouseClick(toggle);
        verify(rc.dismissed);
        qc._rejected = ["tomorrow"];
        qc._overridePriority = "P1";
        qc.close();
        tryVerify(() => !qc.visible);
        const restored = openCapture();
        const field = findChild(restored, "qc-input");
        compare(field.text, raw);
        compare(restored._rejected[0], "tomorrow");
        compare(restored._overridePriority, "P1");
        verify(!findChild(restored, "reminder-capture").active);
        field.clear();
        restored.close();
        tryVerify(() => !restored.visible);
        verify(!AppController.captureDraftFor(AppController.activeProfileId).text);
    }

    function test_enter_spam_makes_one() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "напомни мне selfrem спам");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        wait(50);
        compare(spy.count, 1, "Enter spam made more than one");
        madeTask(spy, 0);
    }

    function test_a_phrase_alone_says_what_is_missing() {
        const qc = openCapture();
        const spy = spyOn(qc);
        type(qc, "напомни мне");
        keyClick(Qt.Key_Return);
        wait(30);
        compare(spy.count, 0);
        compare(qc._hint, I18n.t("self.empty"));
        verify(qc.opened);
        qc.close();
    }

    function test_not_a_reminder() {
        const qc = openCapture();
        type(qc, "напоминание о встрече selfrem");
        verify(!findChild(qc, "reminder-capture").visible, "a title read as a reminder");
        qc.close();
    }

    function test_ctrl_n_editor_makes_a_reminder_too() {
        const te = createTemporaryQmlObject('import TodoCpp; TaskEditor { }', host);
        te.showFor(AppController.newTaskDraft(""));
        tryVerify(() => te.opened);
        const title = findChild(te, "te-title");
        title.forceActiveFocus();
        const id = AppController.newQuickTaskDraft().id;
        title.text = "напомни мне проверить пайплайн selfrem через 20 минут";
        const rc = findChild(te, "reminder-capture");
        tryVerify(() => rc.visible, 1000, "no reminder preview in the editor");
        // The shared row keeps the reversible literal action, without
        // repeating the reminder as an ordinary task schedule.
        const preview = findChild(te, "te-title-read");
        verify(!Array.from(preview.children).some(c => c.visible && c.objectName.startsWith("te-read-")));
        const literal = findChild(te, "te-literal");
        verify(literal.visible);
        mouseClick(literal);
        tryCompare(rc, "visible", false);
        compare(title.text, "напомни мне проверить пайплайн selfrem через 20 минут");
        mouseClick(literal);
        tryCompare(rc, "visible", true);
        tryCompare(title, "activeFocus", true);
        findChild(te, "te-checklist-add").text = "Сверить последние логи";
        keyClick(Qt.Key_Return);
        tryVerify(() => !te.opened);
        tc.made.push(id);
        const t = AppController.taskById(id);
        compare(t.title, "проверить пайплайн selfrem");
        verify(t.reminder);
        compare(AppController.taskChecklistText(id), "- Сверить последние логи");
        const mins = (new Date(t.remindAt).getTime() - Date.now()) / 60000;
        verify(mins > 15 && mins <= 21, "not in 20 minutes: " + mins);
    }

    function test_today_lists_them_with_a_bell() {
        AppController.selectedDate = AppController.today;
        const now = new Date();
        const at = AppController.reminderDraft("напомни мне selfrem в банк сегодня в 23:59", now);
        AppController.saveTask(at);
        tc.made.push(at.id);
        const none = AppController.reminderDraft("напомни мне selfrem домен", now, "none");
        AppController.saveTask(none);
        tc.made.push(none.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const rows = v.rows.filter(r => r.block && r.block.reminder && (r.block.id === at.id || r.block.id === none.id));
        compare(rows.length, 2);
        const timed = rows.filter(r => r.block.id === at.id)[0];
        const later = rows.filter(r => r.block.id === none.id)[0];
        verify(!timed.block.someday);
        verify(later.block.someday, "not under someday");
        verify(v.rows.some(r => r.block && r.block.somedayFirst && r.start <= later.start), "no rule above someday");
        verify(later.start > timed.start, "someday is not at the bottom");
        compare(v._sub("task", timed.block), I18n.t("today.reminder"));
        compare(v._somedayWord(later.block), I18n.t("today.someday"));
    }
}
