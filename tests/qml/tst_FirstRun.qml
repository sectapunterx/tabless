// The first run (APP-271): the input line on Today makes a task with its
// date read from the line, and the example is a profile of its own that
// comes and goes without touching the person's tasks.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "FirstRun"
    when: windowShown
    visible: true
    width: 1000
    height: 700

    Item { id: host; anchors.fill: parent }

    function cleanup() {
        AppController.saveCaptureDraft(AppController.activeProfileId, ({}), "first");
    }

    function test_the_line_makes_a_task_with_its_date() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 800 }', host);
        const input = findChild(hero, "first-run-input");
        verify(input !== null);
        const before = AppController.tasks.rowCount();
        input.text = "first run demo tomorrow 12:00 p1";
        const id = hero.submit();
        verify(id.length > 0, "no task made");
        compare(AppController.tasks.rowCount(), before + 1);
        const t = AppController.taskById(id);
        compare(t.title, "first run demo");
        compare(t.priority, "P1");
        verify(AppController.welcomeSeen, "the first task did not end the first run");
        compare(input.text, "");
        AppController.deleteTask(id);
    }

    function test_date_words_can_be_corrected_before_the_first_save() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 540 }', host);
        const input = findChild(hero, "first-run-input");
        const when = findChild(hero, "first-run-when");
        const before = AppController.tasks.rowCount();
        const original = AppController.selectedDate;
        try {
            input.text = "tomorrow 10:00";
            tryVerify(() => when.visible);
            mouseClick(findChild(hero, "first-run-add"));
            compare(input.text, "tomorrow 10:00");
            verify(findChild(hero, "first-run-error").visible);
            compare(AppController.tasks.rowCount(), before);
            input.text = "Discuss tomorrow";
            tryVerify(() => hero._shown === input.text && when.visible);
            when.removed();
            verify(!when.visible);
            verify(input.activeFocus);
            input.text = "Discuss tomorrow with the team";
            tryVerify(() => hero._shown === input.text);
            verify(!when.visible, "editing the title rescheduled a rejected date");
            const id = hero.submit();
            verify(id.length > 0);
            compare(AppController.taskById(id).title, "Discuss tomorrow with the team");
            AppController.undo();
            compare(AppController.tasks.rowCount(), before);
        } finally {
            AppController.selectedDate = original;
        }
    }

    function test_return_to_the_single_undated_task_in_a_quiet_day() {
        const owner = AppController.activeProfileId;
        const oldDate = AppController.selectedDate;
        const fresh = AppController.createProfile("FirstUndated", "");
        try {
            AppController.activeProfileId = fresh;
            const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 540 }', host);
            const input = findChild(hero, "first-run-input");
            input.text = "Check retry logs";
            const id = hero.submit();
            verify(id.length > 0);
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
            const empty = findChild(v, "today-empty");
            const action = findChild(v, "today-empty-open");
            tryVerify(() => empty.visible && empty.text.indexOf("Check retry logs") >= 0);
            const opened = [];
            v.taskClicked.connect((key) => opened.push(key));
            const board = findChild(v, "today-first-board");
            const routes = [];
            v.taskBoardRequested.connect(key => routes.push(key));
            tryVerify(() => board.visible && !findChild(v, "today-undated").visible);
            verify(!findChild(v, "today-facts").visible);
            verify(!action.showTip);
            const dayList = findChild(v, "today-day");
            const side = findChild(v, "today-side");
            tryVerify(() => dayList.footerItem && dayList.footerItem.height > 0);
            if (v.stacked && side.visible) {
                tryVerify(() => dayList.footerItem.mapToItem(side, 0, dayList.footerItem.height).y <= 0,
                          1000, "People obscures the next task input");
            }
            board.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(routes.length, 1);
            compare(routes[0], id);
            action.forceActiveFocus();
            keyClick(Qt.Key_Return);
            tryVerify(() => opened.length === 1);
            compare(opened[0], id);
            // Even before the next queued update a stale day must not open
            // the same-looking key from the profile just switched to.
            v.activeView = false;
            AppController.activeProfileId = owner;
            action.activated();
            board.clicked();
            compare(opened.length, 1);
            compare(routes.length, 1);
        } finally {
            AppController.activeProfileId = owner;
            AppController.selectedDate = oldDate;
            AppController.deleteProfile(fresh);
        }
    }

    function test_undated_task_can_be_planned_or_completed_after_the_toast() {
        const owner = AppController.activeProfileId;
        const oldDate = AppController.selectedDate;
        const fresh = AppController.createProfile("FirstActions", "");
        try {
            AppController.activeProfileId = fresh;
            const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 540 }', host);
            findChild(hero, "first-run-input").text = "Check retry logs";
            const id = hero.submit();
            verify(!!id);
            const view = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
            const plan = findChild(view, "today-first-plan");
            const done = findChild(view, "today-first-done");
            const picker = findChild(view, "today-first-plan-picker");
            tryVerify(() => plan.visible && done.visible);
            plan.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryCompare(picker, "opened", true);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !picker.visible && plan.activeFocus);
            keyClick(Qt.Key_Return);
            tryCompare(picker, "opened", true);
            const day = new Date(AppController.today);
            day.setDate(day.getDate() + 1);
            day.setHours(11, 0, 0, 0);
            picker.pickedAt(day, true);
            picker.close();
            const planned = AppController.taskById(id);
            compare(planned.scheduledAt.getTime(), day.getTime());
            verify(planned.scheduledHasTime);
            verify(!planned.dueAt || isNaN(planned.dueAt.getTime()));
            tryVerify(() => !plan.visible);
            AppController.undo();
            AppController.selectedDate = AppController.today;
            tryVerify(() => done.visible);
            done.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(AppController.statusCategory(AppController.taskById(id).status), "done");
            tryVerify(() => !done.visible);
        } finally {
            AppController.activeProfileId = owner;
            AppController.selectedDate = oldDate;
            AppController.deleteProfile(fresh);
        }
    }

    function test_unfinished_line_stays_with_its_profile_and_never_uses_another_target() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 500; property string review: ""; onReviewRequested: (raw, rejected) => review = raw }', host);
        const input = findChild(hero, "first-run-input");
        const own = AppController.activeProfileId;
        const before = AppController.tasks.rowCount();
        input.text = "Private draft";
        const other = AppController.createProfile("FirstRunOther", "");
        try {
            AppController.activeProfileId = other;
            compare(input.text, "");
            input.text = "Other draft";
            AppController.activeProfileId = own;
            compare(input.text, "Private draft");
            input.text = "Review +FirstRunOther";
            compare(hero.submit(), "");
            compare(hero.review, input.text);
            compare(AppController.activeProfileId, own);
            compare(AppController.tasks.rowCount(), before);
        } finally {
            AppController.activeProfileId = own;
            AppController.deleteProfile(other);
        }
    }

    function test_sources_are_one_menu_and_cancel_restores_the_trigger() {
        const saved = AppController.appSettingsJson;
        try {
            for (const style of ["bold", "quiet"]) {
                Style.apply(style);
                const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 455 }', host);
                const trigger = findChild(hero, "first-run-sources-click");
                const menu = findChild(hero, "first-run-source-menu");
                const input = findChild(hero, "first-run-input");
                input.text = "draft-import";
                verify(!menu.visible);
                trigger.forceActiveFocus(Qt.TabFocusReason);
                keyClick(Qt.Key_Return);
                tryCompare(menu, "opened", true);
                for (const id of ["connect", "import", "example", "find-repos"])
                    verify(findChild(hero, "first-run-" + id) !== null, id);
                keyClick(Qt.Key_Escape);
                tryCompare(menu, "visible", false);
                tryVerify(() => trigger.activeFocus);
                compare(input.text, "draft-import");
                hero.visible = false;
            }
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    function test_key_link_works_when_the_shortcut_is_unbound() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 500 }', host);
        const link = findChild(hero, "first-run-keys");
        const trigger = findChild(hero, "first-run-keys-click");
        const original = AppController.shortcutFor("hotkeys.open");
        let opened = 0;
        hero.keysRequested.connect(() => ++opened);
        try {
            verify(link.visible && link.text.includes(I18n.shortcut("hotkeys.open")));
            verify(AppController.setShortcut("hotkeys.open", ""));
            tryCompare(link, "text", I18n.t("first.key.keys"));
            trigger.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(opened, 1);
        } finally {
            AppController.setShortcut("hotkeys.open", original);
        }
    }

    function test_ticket_key_is_a_local_title_and_does_not_claim_the_number() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 520 }', host);
        const input = findChild(hero, "first-run-input");
        const keepDay = AppController.selectedDate;
        input.text = "PAY-211";
        tryCompare(findChild(hero, "first-run-sub"), "text", I18n.t("first.localKey"));
        verify(!findChild(hero, "first-run-literal").visible);
        const id = hero.submit();
        verify(!!id && id !== "PAY-211");
        try {
            const task = AppController.taskById(id);
            compare(task.title, "PAY-211");
            compare(task.externalProvider, "");
            compare(AppController.captureDraftFor(AppController.activeProfileId, "first").text || "", "");
        } finally {
            AppController.deleteTask(id);
            AppController.selectedDate = keepDay;
        }
    }

    function test_estimate_and_tags_are_visible_and_can_stay_in_the_title() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 520 }', host);
        const input = findChild(hero, "first-run-input");
        const estimate = findChild(hero, "first-run-estimate");
        const details = findChild(hero, "first-run-details");
        input.text = "таймаут 15м p1 #api";
        tryVerify(() => estimate.visible && details.visible);
        compare(estimate.value, I18n.fmtMinutes(15));
        verify(details.text.includes("P1") && details.text.includes("#api"));
        estimate.removed();
        verify(!estimate.visible && hero._preview.title.includes("15м"));
        hero.toggleLiteral();
        verify(!details.visible);
        compare(hero._preview.title, input.text);
        input.clear();
        verify(!hero._literal && !hero._shown);
    }

    function test_first_reminder_opens_review_instead_of_scheduling_a_task() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 520 }', host);
        const input = findChild(hero, "first-run-input");
        const before = AppController.tasks.rowCount();
        const opened = [];
        hero.reviewRequested.connect(raw => opened.push(raw));
        input.text = "напомни завтра в 17:00 проверить возврат";
        tryVerify(() => findChild(hero, "first-run-remind").visible);
        verify(!findChild(hero, "first-run-when").visible);
        compare(findChild(hero, "first-run-add").text, I18n.t("first.reviewTime"));
        compare(hero.submit(), "");
        compare(opened.length, 1);
        compare(opened[0], input.text);
        compare(AppController.tasks.rowCount(), before);
        hero.toggleLiteral();
        verify(!findChild(hero, "first-run-remind").visible);
        compare(hero._preview.title, input.text);
    }

    function test_existing_ticket_goes_to_capture_review_without_a_duplicate() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 520 }', host);
        const input = findChild(hero, "first-run-input");
        const existing = AppController.quickTaskDraft("PAY-515 Already here", new Date());
        verify(AppController.saveCapturedTask(existing, ({})));
        const before = AppController.tasks.rowCount();
        try {
            let review = "";
            hero.reviewRequested.connect(raw => { review = raw; });
            input.text = "PAY-515";
            compare(hero.submit(), "");
            compare(review, "PAY-515");
            compare(AppController.tasks.rowCount(), before);
            compare(AppController.taskById(existing.id).title, "Already here");
        } finally {
            AppController.deleteTask(existing.id);
        }
    }

    function test_date_only_can_stay_text_after_closing_and_reopening_the_editor() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 480 }', host);
        const input = findChild(hero, "first-run-input");
        const keepDay = AppController.selectedDate;
        input.text = "tomorrow 10:00";
        compare(hero.submit(), "");
        compare(findChild(hero, "first-run-error").text, I18n.t("first.dateOnly"));
        const keep = findChild(hero, "first-run-literal-click");
        keep.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => input.activeFocus && hero._literal);
        hero.visible = false;
        const restored = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 480 }', host);
        verify(restored._literal);
        const id = restored.submit();
        verify(!!id);
        try {
            const task = AppController.taskById(id);
            compare(task.title, "tomorrow 10:00");
            verify(!task.scheduledAt || isNaN(task.scheduledAt.getTime()));
        } finally {
            AppController.deleteTask(id);
            AppController.selectedDate = keepDay;
        }
    }

    function test_example_is_its_own_profile() {
        const own = AppController.activeProfileId;
        const ownTasks = AppController.tasks.rowCount();
        AppController.openExample();
        compare(AppController.activeProfileId, "tabless-example");
        verify(AppController.tasks.rowCount() > 0);
        const profiles = AppController.profiles.length;
        AppController.activeProfileId = own;
        AppController.openExample();
        compare(AppController.profiles.length, profiles, "a second example was made");
        AppController.removeExample();
        verify(!AppController.hasExample());
        compare(AppController.activeProfileId === "tabless-example", false);
        AppController.activeProfileId = own;
        compare(AppController.tasks.rowCount(), ownTasks, "the person's tasks changed");
    }

    function test_the_placeholder_can_be_copied_literally() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 800 }', host);
        const input = findChild(hero, "first-run-input");
        const ph = I18n.t("first.placeholder");
        input.text = ph;
        const keepDay = AppController.selectedDate;
        const id = hero.submit();
        verify(id.length > 0);
        const t = AppController.taskById(id);
        verify(t.title.length > 0 && ph.startsWith(t.title));
        verify(t.scheduledAt && !isNaN(t.scheduledAt.getTime()));
        AppController.deleteTask(id);
        AppController.selectedDate = keepDay;
    }

    // A5-10: the first task, made for another day, is shown on its day.
    function test_a_first_task_for_another_day_is_shown_on_its_day() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 800 }', host);
        const input = findChild(hero, "first-run-input");
        const keepDay = AppController.selectedDate;
        AppController.selectedDate = AppController.today;
        input.text = "first run later in 3 days";
        const id = hero.submit();
        verify(id.length > 0);
        const t = AppController.taskById(id);
        compare(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd"), Qt.formatDate(t.scheduledAt, "yyyy-MM-dd"));
        AppController.deleteTask(id);
        AppController.selectedDate = keepDay;
    }

    // Esc takes the caret out of the field before page shortcuts run.
    function test_esc_leaves_the_field_for_the_page_keys() {
        const hero = createTemporaryQmlObject('import TodoCpp; FirstRunHero { width: 800 }', host);
        const input = findChild(hero, "first-run-input");
        hero.focusInput();
        verify(input.activeFocus);
        keyClick(Qt.Key_Escape);
        verify(!input.activeFocus, "Esc left the caret in the field");
        keyClick(Qt.Key_D);
        compare(input.text, "", "d went into the field");
    }
}
