// EventEditor (DG-120): the meeting as a right panel that saves on its own.
// The time parsing it keeps, showForId() pulling a saved event back, the
// autosave, the "When" row, the one-line input (EventCapture) and the rule
// words (EventRule.js), and the read-only subscription meeting.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp
import "../../qml/EventRule.js" as EventRule

TestCase {
    id: tc
    name: "EventEditor"
    when: windowShown
    visible: true
    width: 500
    height: 500

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    // The popup instantiates against the live singletons; defaults hold and
    // pickedDate starts out bound to AppController.selectedDate.
    function test_when_time_focus_shows_real_text() {
        const ed = make('import TodoCpp; EventEditor { width: 470; height: 480 }');
        const base = new Date(2032, 0, 7);
        const day = new Date(2032, 0, 8);
        const event = AppController.newEventDraft(10, base);
        event.title = "Разбор CI и план дежурств — интерфейс корпоративного приложения";
        event.end = 10.25;
        event.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(event);
        try {
            const occ = AppController.eventOccurrences(day, day).find(o => o.id === event.id);
            ed.showForOccurrence(occ, "when");
            const when = findChild(ed, "event-when");
            const title = findChild(ed, "event-title");
            tryVerify(() => when.activeFocus && title.lineCount > 1);
            verify(when.text.length > 0);
            compare(when.text, ed.whenLabel());
            compare(when.selectedText, ed.whenLabel());
            title.forceActiveFocus();
            keyClick(Qt.Key_Return);
            tryVerify(() => when.activeFocus);
            compare(when.selectedText, ed.whenLabel());
        } finally {
            ed.close();
            AppController.clearPendingUndo();
            AppController.deleteEvent(event.id);
        }
    }

    function test_panel_keeps_actions_in_reach_and_picker_preserves_duration() {
        const ed = make('import TodoCpp; EventEditor { width: 410; height: 395 }');
        const base = new Date(2032, 0, 7);
        const event = AppController.newEventDraft(10.25, base);
        event.title = "Review quarter-hour schedule";
        event.url = "https://meet.example.invalid/abc";
        event.end = 11;
        event.notes = "Topic\n".repeat(80);
        AppController.saveEvent(event);
        try {
            ed.showForId(event.id);
            const day = findChild(ed, "event-change-day");
            const picker = findChild(ed, "event-day-picker");
            const scroll = findChild(ed, "event-scroll");
            const close = findChild(ed, "event-close");
            const note = findChild(ed, "event-meeting-note");
            const join = findChild(ed, "event-join");
            tryVerify(() => day.visible && day.width > 0 && join.visible && note.visible && scroll.height > 0);
            waitForRendering(day);
            mouseClick(day);
            tryCompare(picker, "opened", true);
            compare(picker.minute, 15);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Return);
            tryVerify(() => !picker.visible && ed.opened);
            const moved = AppController.eventById(event.id);
            compare(Qt.formatDate(moved.date, "yyyy-MM-dd"), "2032-01-08");
            compare(moved.start, 10.25);
            compare(moved.end, 11);
            scroll.contentY = scroll.contentHeight - scroll.height;
            verify(scroll.contentY > 0);
            for (const control of [close, note, join]) {
                const pos = control.mapToItem(ed, 0, 0);
                verify(pos.x >= 0 && pos.x + control.width <= ed.width && pos.y >= 0
                       && pos.y + control.height <= ed.height, control.objectName + " clipped");
                verify(pos.y + control.height <= scroll.y || pos.y >= scroll.y + scroll.height);
            }
        } finally {
            ed.close();
            AppController.deleteEvent(event.id);
            AppController.clearPendingUndo();
        }
    }

    function test_smoke_load() {
        const ed = make('import TodoCpp; EventEditor { }');
        compare(ed.eventId, "");
        verify(!ed.visible, "the panel starts closed");
        compare(Qt.formatDate(ed.pickedDate, "yyyy-MM-dd"),
                Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd"));
    }

    function test_meeting_note_button_uses_the_occurrence_not_the_first_matching_series_id() {
        const ed = make('import TodoCpp; EventEditor { width: 480; height: 480 }');
        const first = new Date(2032, 0, 5);
        const day = new Date(2032, 0, 6);
        const event = AppController.newEventDraft(23.5, first);
        event.title = "Late check-in";
        event.endDate = day;
        event.end = 0.5;
        event.rrule = "FREQ=DAILY;COUNT=3";
        const view = AppController.currentView;
        const previous = AppController.activeNoteId;
        AppController.saveEvent(event);
        let noteId = "";
        try {
            const matches = AppController.eventOccurrences(day, day).filter(o => o.id === event.id);
            compare(matches.length, 2);
            ed.showForOccurrence(matches.find(o => Qt.formatDate(o.date, "yyyy-MM-dd") === "2032-01-06"));
            const note = findChild(ed, "event-meeting-note");
            compare(note.sourceDay, "2032-01-06");
            note.clicked();
            noteId = AppController.activeNoteId;
            verify(!!noteId);
            compare(AppController.meetingNoteIdFor(event.id, event.title, day, "2032-01-06"), noteId);
            compare(AppController.meetingNoteIdFor(event.id, event.title, day, "2032-01-05"), "");
        } finally {
            ed.close();
            if (noteId && noteId !== previous) AppController.deleteNote(noteId);
            if (previous) AppController.activeNoteId = previous;
            AppController.currentView = view;
            AppController.deleteEvent(event.id);
        }
    }

    function test_moving_a_meeting_never_retargets_its_task_by_an_unqualified_key() {
        const ed = make('import TodoCpp; EventEditor { width: 480; height: 480 }');
        const ev = AppController.newEventDraft(10, new Date());
        ev.taskId = "synthetic-task";
        AppController.saveEvent(ev);
        try {
            ed.showForId(ev.id);
            const change = findChild(ed, "event-confirm-profile");
            ed.selectProfile("");
            tryCompare(change, "opened", true);
            keyClick(Qt.Key_Escape);
            tryCompare(change, "visible", false);
            compare(ed.taskId, ev.taskId);
            compare(ed.profileId, ev.profileId);
            ed.selectProfile("");
            tryCompare(change, "opened", true);
            findChild(change, "event-confirm-unlink").clicked();
            tryCompare(change, "visible", false);
            compare(AppController.eventById(ev.id).taskId, "");
            compare(AppController.eventById(ev.id).profileId, "");
        } finally {
            ed.close();
            AppController.deleteEvent(ev.id);
        }
    }

    function test_calendar_review_is_bound_to_the_source_revision_and_current_rights() {
        const ed = make('import TodoCpp; EventEditor { }');
        const source = { version: "read1", actions: ["accepted", "tentative"], writeEnabled: true };
        ed.pendingVersion = source.version;
        ed.pendingAction = "accepted";
        verify(ed.reviewStillCurrent(source));
        verify(ed.reviewStillCurrent(Object.assign({}, source, { updated: "another-calendar" })));
        verify(!ed.reviewStillCurrent(Object.assign({}, source, { busy: true })));
        verify(!ed.reviewStillCurrent(Object.assign({}, source, { actions: ["tentative"] })));
        verify(!ed.reviewStillCurrent(Object.assign({}, source, { version: "read2" })));
        verify(!ed.reviewStillCurrent(Object.assign({}, source, { writeEnabled: false })));
        ed.pendingAction = "";
        verify(!ed.reviewStillCurrent(source));
    }

    // _formatHour is the inverse of the fractional-hour model encoding.
    function test_format_hour() {
        const ed = make('import TodoCpp; EventEditor { }');
        compare(ed._formatHour(9.5), "09:30");
        compare(ed._formatHour(14), "14:00");
        compare(ed._formatHour(0), "00:00");
        compare(ed._formatHour(9.75), "09:45");
    }

    // parseHour: "HH:MM" resolves to a fractional hour via the chrono parser,
    // and the plain split(":") fallback gives the same answer, so the compare
    // holds on either path. Empty / garbage input degrades to 0.
    function test_parse_hour() {
        const ed = make('import TodoCpp; EventEditor { }');
        compare(ed.parseHour("14:30"), 14.5);
        compare(ed.parseHour("9:00"), 9);
        compare(ed.parseHour(""), 0);
        compare(ed.parseHour("garbage"), 0);
    }

    // A text field accepts any number, so parseHour has to answer with an hour
    // that exists. The saved range is clamped in C++ as well
    // (heap::cal::clampHours), but the editor must not display 99:00 back.
    //
    // Only the split(":") fallback needs the guard: the chrono path reads a
    // real QTime, so it can never hand back an hour outside 0..23 (it reads
    // "-3:00" as 3:00, which is its business, not this clamp's).
    function test_parse_hour_stays_inside_the_day() {
        const ed = make('import TodoCpp; EventEditor { }');
        compare(ed.parseHour("99:00"), 24);
        compare(ed.parseHour("25:30"), 24);
        compare(ed.parseHour("24:00"), 24);
        compare(ed.parseHour("23:59"), 23 + 59 / 60);
    }

    // TIME-22: an end at midnight is the end of the event's day. In 12h the
    // field shows it as "12:00am", which read back as 0 — before any start —
    // and the event could not be saved.
    function test_midnight_end_is_end_of_day() {
        const ed = make('import TodoCpp; EventEditor { }');
        ed.pickedDate = new Date(2026, 9, 5);
        ed.pickedEndDate = new Date(2026, 9, 5);
        compare(ed.parseEndStrict("12:00am"), 24);
        compare(ed.parseEndStrict("00:00"), 24);
        compare(ed.parseEndStrict("24:00"), 24);
        compare(ed.parseEndStrict("12:00pm"), 12);
        // Across midnight the end date says which midnight it is.
        ed.pickedEndDate = new Date(2026, 9, 6);
        compare(ed.parseEndStrict("00:00"), 0);
    }

    // parseHourRange: a numeric time range expands to [start, end]; a single
    // time or empty input yields null (the invalid-end guard). Numeric range
    // forms are locale-independent in the chrono parser (see
    // tests/test_chrono_parser.cpp Range* cases).
    function test_parse_hour_range() {
        const ed = make('import TodoCpp; EventEditor { }');
        const r = ed.parseHourRange("14:00-15:00");
        verify(r !== null, "numeric range must parse");
        compare(r[0], 14);
        compare(r[1], 15);
        verify(ed.parseHourRange("") === null, "empty input is not a range");
        verify(ed.parseHourRange("14:00") === null, "single time is not a range");
    }

    // showForId: a saved event round-trips through the events model back into
    // the editor — eventId and pickedDate reflect the stored row and the popup
    // opens. The shared test profile persists between runs, so the probe day
    // is emptied of leftover events first and the event is deleted afterwards.
    function test_show_for_id_populates_from_model() {
        const day = new Date();
        day.setDate(day.getDate() + 410);
        day.setHours(0, 0, 0, 0);

        const evs = AppController.events;
        for (let i = evs.rowCount() - 1; i >= 0; i--) {
            const idx = evs.index(i, 0);
            const d = evs.data(idx, Qt.UserRole + 7);   // DateRole
            if (d && d.getFullYear
                && d.getFullYear() === day.getFullYear()
                && d.getMonth() === day.getMonth()
                && d.getDate() === day.getDate())
                AppController.deleteEvent(String(evs.data(idx, Qt.UserRole + 1)));
        }

        const ev = AppController.newEventDraft(10, day);
        ev.title = "event-editor probe";
        ev.type = "oneone";
        ev.end = 11;
        ev.attendees = "@qa";
        ev.date = day;
        ev.context = "editor-probe-ctx";
        AppController.saveEvent(ev);

        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForId(ev.id);

        verify(ed.visible, "showForId opens the panel");
        compare(ed.eventId, ev.id);
        compare(Qt.formatDate(ed.pickedDate, "yyyy-MM-dd"),
                Qt.formatDate(day, "yyyy-MM-dd"));

        ed.close();
        AppController.deleteEvent(ev.id);   // leave the shared profile clean
    }

    // "No type" is offered first, and an event saved with it reopens on it.
    function test_untyped_event_round_trips() {
        const ed = make('import TodoCpp; EventEditor { }');
        compare(ed.types[0], "none");
        const day = new Date();
        day.setDate(day.getDate() + 420);
        day.setHours(0, 0, 0, 0);
        const ev = AppController.newEventDraft(10, day);
        ev.title = "untyped probe";
        ev.type = "imported-kind";
        ev.end = 10.5;
        ev.date = day;
        AppController.saveEvent(ev);
        ed.showForId(ev.id);
        compare(ed.type, "none", "unknown types read as untyped");
        compare(ed._draft().type, "none");
        ed.close();
        AppController.deleteEvent(ev.id);
    }

    // Edits save themselves: the title after a pause, "When" on Enter.
    function test_edits_save_themselves() {
        const day = new Date();
        day.setDate(day.getDate() + 430);
        day.setHours(0, 0, 0, 0);
        const ev = AppController.newEventDraft(10, day);
        ev.title = "autosave probe";
        ev.end = 11;
        ev.date = day;
        AppController.saveEvent(ev);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForId(ev.id);
        const title = findChild(ed, "event-title");
        title.text = "autosave probe renamed";
        tryVerify(() => AppController.eventById(ev.id).title === "autosave probe renamed", 3000);
        compare(ed.applyWhen("15:00-16:30"), "");
        const saved = AppController.eventById(ev.id);
        compare(saved.start, 15);
        compare(saved.end, 16.5);
        compare(Qt.formatDate(saved.date, "yyyy-MM-dd"), Qt.formatDate(day, "yyyy-MM-dd"), "a bare time keeps the day");
        compare(ed.applyWhen("qqq zzz"), I18n.t("event.when.unknown"));
        compare(ed.applyWhen(ed.whenLabel()), "", "the label read back changes nothing");
        ed.setRepeat("weekly");
        compare(AppController.eventById(ev.id).rrule, "FREQ=WEEKLY");
        ed.close();
        AppController.deleteEvent(ev.id);
    }

    // "9am-5pm" keeps each end's am/pm (A6-1), and "22:00-01:00" ends the
    // next morning instead of being cut to the old length (A6-2).
    function test_when_ranges_across_meridiem_and_midnight() {
        const day = new Date();
        day.setDate(day.getDate() + 431);
        day.setHours(0, 0, 0, 0);
        const ev = AppController.newEventDraft(22, day);
        ev.title = "late sync probe";
        ev.end = 23;
        ev.date = day;
        AppController.saveEvent(ev);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForId(ev.id);
        compare(ed.applyWhen("9am-5pm"), "");
        compare(ed.startHour, 9);
        compare(ed.endHour, 17);
        compare(ed.applyWhen("11am-1pm"), "");
        compare(ed.startHour, 11);
        compare(ed.endHour, 13);
        compare(ed.applyWhen("22:00-01:00"), "");
        compare(ed.startHour, 22);
        compare(ed.endHour, 1);
        compare(ed._spanDays(), 1, "the meeting ends the next day");
        const saved = AppController.eventById(ev.id);
        compare(saved.start, 22);
        compare(saved.end, 1);
        compare(Qt.formatDate(saved.endDate, "yyyy-MM-dd"),
                Qt.formatDate(new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1), "yyyy-MM-dd"));
        // REG-2: a lone time keeps the 3 h across midnight; a same-day range
        // typed after it is one morning again, not a 25-hour meeting.
        compare(ed.applyWhen("23:00"), "");
        compare(ed.startHour, 23);
        compare(ed.endHour, 2);
        compare(ed._spanDays(), 1);
        compare(ed.applyWhen("10:00-11:30"), "");
        compare(ed.startHour, 10);
        compare(ed.endHour, 11.5);
        compare(ed._spanDays(), 0, "the overnight end does not stick");
        const oneDay = AppController.eventById(ev.id).endDate;
        verify(!oneDay || !oneDay.getFullYear || Qt.formatDate(oneDay, "yyyy-MM-dd") === Qt.formatDate(day, "yyyy-MM-dd"),
               "the saved meeting ends on its own day");
        compare(ed.applyWhen("9:00"), "");
        compare(ed.endHour, 10.5);
        compare(ed._spanDays(), 0);
        ed.close();
        AppController.deleteEvent(ev.id);
    }

    // The words of a rule, and what the one-line input takes out first.
    function test_rule_words() {
        const fri = new Date(2026, 9, 9);
        if (I18n.lang === "ru") {
            compare(EventRule.describe("FREQ=WEEKLY", fri, I18n), "каждую неделю по пятницам");
            compare(EventRule.describe("FREQ=WEEKLY;INTERVAL=2", fri, I18n), "раз в 2 недели");
        }
        compare(EventRule.describe("", fri, I18n), I18n.t("event.repeat.none"));
        compare(EventRule.describe("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO", fri, I18n),
                I18n.count(2, "event.repeat.everyNWeeks") + " · " + I18n.dayName(1).toLowerCase());
        for (const raw of ["FREQ=MONTHLY;BYDAY=-1FR", "FREQ=MONTHLY;BYMONTHDAY=-1", "FREQ=YEARLY;INTERVAL=2"])
            compare(EventRule.describe(raw, fri, I18n), raw);
        // F1-new-15: a month rule on a day names the day.
        compare(EventRule.describe("FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=15", fri, I18n),
                I18n.count(2, "event.repeat.everyNMonths") + " · " + I18n.t("repeat.monthDay").arg("15"));
        compare(EventRule.describe("FREQ=MONTHLY;BYMONTHDAY=1", fri, I18n),
                I18n.t("event.repeat.monthly") + " · " + I18n.t("repeat.monthDay").arg("1"));
        const x =EventRule.extract("Ретро спринта пт 16:00 на 1 ч каждые 2 недели");
        compare(x.rule, "FREQ=WEEKLY;INTERVAL=2");
        compare(x.minutes, 60);
        compare(x.text, "Ретро спринта пт 16:00");
        compare(EventRule.fromChrono("every:fri"), "FREQ=WEEKLY;BYDAY=FR");
        compare(EventRule.fromChrono("every:weekday"), "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR");
        // B7: interval repeats and lists of days.
        compare(EventRule.fromChrono("every:mon,wed"), "FREQ=WEEKLY;BYDAY=MO,WE");
        compare(EventRule.fromChrono("every:2:day"), "FREQ=DAILY;INTERVAL=2");
        compare(EventRule.fromChrono("every:3:week"), "FREQ=WEEKLY;INTERVAL=3");
        compare(EventRule.fromChrono("every:2:month:15"), "FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=15");
        compare(EventRule.fromChrono("every:2:mon"), "");
        if (I18n.lang === "ru")
            compare(EventRule.describe("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH", fri, I18n), "раз в 2 недели · пн, чт");
        // Words in the custom row's field read as a rule.
        compare(EventRule.fromChrono(AppController.recurrenceFromText("every 3 weeks")), "FREQ=WEEKLY;INTERVAL=3");
        compare(EventRule.fromChrono(AppController.recurrenceFromText("пн, ср")), "FREQ=WEEKLY;BYDAY=MO,WE");
        // EYE-24: a bare length and weekly words chrono does not read.
        const w = EventRule.extract("Созвон по релизу завтра 11:00 30м каждую среду");
        compare(w.minutes, 30);
        compare(w.rule, "FREQ=WEEKLY;BYDAY=WE");
        compare(w.text, "Созвон по релизу завтра 11:00");
        compare(EventRule.extract("Sync every mon, wed and fri 9:00").rule, "FREQ=WEEKLY;BYDAY=MO,WE,FR");
        compare(EventRule.extract("Ретро по средам и пятницам").rule, "FREQ=WEEKLY;BYDAY=WE,FR");
        compare(EventRule.extract("Sync weekly").rule, "FREQ=WEEKLY");
        compare(EventRule.extract("Синк еженедельно").rule, "FREQ=WEEKLY");
        compare(EventRule.extract("Sync 10:00 1h").minutes, 60);
        // "через 30 мин" is when it starts, not how long it lasts.
        compare(EventRule.extract("созвон через 30 мин").minutes, 0);
        compare(EventRule.extract("встреча по вт").rule, "", "по takes the plural");
        compare(EventRule.firstOn("FREQ=WEEKLY;BYDAY=WE", new Date(2026, 9, 13)).getDate(), 14);
        compare(EventRule.firstOn("FREQ=WEEKLY", new Date(2026, 9, 13)).getDate(), 13);
    }

    // A new meeting comes from one line, with chips for what was read.
    function test_interrupted_meeting_retains_the_original_slot_and_profile_until_commit() {
        const owner = AppController.activeProfileId;
        const cap = make('import TodoCpp; EventCapture { }');
        const before = AppController.captureDraftFor(owner, cap._draftKey);
        const taskDraft = AppController.captureDraftFor(owner);
        const other = AppController.createProfile("Meeting interruption", "");
        const day = new Date();
        day.setDate(day.getDate() + 445);
        day.setHours(0, 0, 0, 0);
        const input = findChild(cap.contentItem, "event-capture-input");
        let made = "";
        cap.created.connect(id => made = id);
        try {
            AppController.activeProfileId = owner;
            AppController.saveCaptureDraft(owner, {}, cap._draftKey);
            const count = AppController.events.rowCount();
            cap.openAt({date:day, start:14.5, end:15.25});
            tryCompare(input, "activeFocus", true);
            input.text = "Review deployment";
            keyClick(Qt.Key_Escape);
            tryCompare(cap, "visible", false);
            compare(AppController.events.rowCount(), count);
            cap.openAt(null);
            tryCompare(input, "activeFocus", true);
            compare(input.text, "Review deployment");
            compare(cap.parsed.start, 14.5);
            compare(cap.parsed.end, 15.25);
            compare(Qt.formatDate(cap.parsed.date, "yyyy-MM-dd"), Qt.formatDate(day, "yyyy-MM-dd"));
            input.text += " again";
            mouseClick(tc, 4, 4);
            tryCompare(cap, "visible", false);
            cap.openAt(null);
            compare(input.text, "Review deployment again");
            input.text += " now";
            AppController.activeProfileId = other;
            tryCompare(cap, "visible", false);
            cap.openAt(null);
            tryCompare(cap, "opened", true);
            compare(input.text, "");
            cap.close();
            AppController.activeProfileId = owner;
            compare(AppController.events.rowCount(), count);
            cap.openAt(null);
            tryCompare(input, "activeFocus", true);
            compare(input.text, "Review deployment again now");
            input.text = "Review deployment";
            keyClick(Qt.Key_Return);
            tryVerify(() => !!made);
            compare(AppController.eventById(made).title, "Review deployment");
            compare(AppController.events.rowCount(), count + 1);
            verify(!AppController.captureDraftFor(owner, cap._draftKey).text);
            compare(AppController.captureDraftFor(owner), taskDraft);
        } finally {
            cap.close();
            AppController.activeProfileId = owner;
            if (made) AppController.deleteEvent(made);
            if (other) AppController.deleteProfile(other);
            AppController.saveCaptureDraft(owner, before, cap._draftKey);
            AppController.clearPendingUndo();
        }
    }

    function test_expired_meeting_draft_waits_for_a_new_time() {
        const cap = make('import TodoCpp; EventCapture { }');
        const owner = AppController.activeProfileId;
        const before = AppController.captureDraftFor(owner, cap._draftKey);
        const input = findChild(cap.contentItem, "event-capture-input");
        const count = AppController.events.rowCount();
        let made = "";
        cap.created.connect(id => made = id);
        try {
            AppController.saveCaptureDraft(owner, {text:"Design review", date:"2020-03-05", start:10, end:11}, cap._draftKey);
            cap.openAt(null);
            tryCompare(input, "activeFocus", true);
            keyClick(Qt.Key_Return);
            verify(cap.opened && cap._error);
            compare(AppController.events.rowCount(), count);
            compare(input.text, "Design review");
            cap.close();
            const next = new Date();
            next.setDate(next.getDate() + 2);
            cap.openAt({date:next, start:10, end:11});
            tryCompare(input, "activeFocus", true);
            keyClick(Qt.Key_Return);
            tryVerify(() => !!made);
            compare(AppController.events.rowCount(), count + 1);
        } finally {
            cap.close();
            if (made) AppController.deleteEvent(made);
            AppController.saveCaptureDraft(owner, before, cap._draftKey);
            AppController.clearPendingUndo();
        }
    }

    function test_pasted_meeting_time_keeps_the_title_and_the_actual_end() {
        const cap = make('import TodoCpp; EventCapture { }');
        const day = new Date(2032, 0, 7);
        cap.slot = {date:day, start:9, end:10};
        const title = "Презентация платёжного API — PAY-211";
        for (const range of ["12:15–12:45", "12:15 — 12:45", "12:15-12:45"]) {
            const result = cap.read(title + " " + range);
            compare(result.title, title);
            compare(result.start, 12.25);
            compare(result.end, 12.75);
            verify(result.words.includes(range));
        }
        const preserved = cap.read("Чекпоинт PAY-321 #billing @max 12:15–12:45");
        compare(preserved.title, "Чекпоинт PAY-321 #billing @max");
        compare(preserved.start, 12.25);
        compare(preserved.end, 12.75);
        const overnight = cap.read("Дежурство 22:30 – 01:15");
        compare(overnight.title, "Дежурство");
        compare(overnight.start, 22.5);
        compare(overnight.end, 1.25);
        compare(overnight.endDate.getDate(), 8);
    }

    function test_meeting_chip_changes_the_slot_or_selects_the_typed_time() {
        const owner = AppController.activeProfileId;
        const cap = make('import TodoCpp; EventCapture { }');
        const before = AppController.captureDraftFor(owner, cap._draftKey);
        const day = new Date(2032, 0, 7);
        const input = findChild(cap.contentItem, "event-capture-input");
        const chip = findChild(cap.contentItem, "event-capture-when");
        verify(input && chip);
        compare(findChild(cap, "event-capture-picker"), null);
        try {
            AppController.saveCaptureDraft(owner, {}, cap._draftKey);
            cap.openAt({date:day, start:14.5, end:15.25});
            tryCompare(cap, "opened", true);
            tryCompare(input, "activeFocus", true);
            input.text = "Review PAY-341";
            verify(!cap.parsed.fromLine && cap.parsed.title === input.text);
            compare(findChild(cap, "event-capture-picker"), null);
            tryVerify(() => chip.visible && chip.width > 0 && chip.height > 0);
            waitForRendering(chip);
            mouseClick(chip);
            const picker = findChild(cap, "event-capture-picker");
            tryCompare(picker, "opened", true);
            compare(picker.hour, 14);
            compare(picker.minute, 30);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Return);
            tryVerify(() => !picker.visible && input.activeFocus);
            compare(input.text, "Review PAY-341");
            compare(cap.parsed.date.getDate(), 8);
            compare(cap.parsed.start, 14.5);
            compare(cap.parsed.end, 15.25);
            input.text += " 11:15–11:45";
            tryVerify(() => cap.parsed.start === 11.25 && cap.parsed.fromLine);
            waitForRendering(chip);
            mouseClick(chip);
            tryVerify(() => input.activeFocus && input.selectedText === "11:15–11:45");
            compare(picker.visible, false);
            compare(cap.parsed.title, "Review PAY-341");
            compare(cap.parsed.end, 11.75);
        } finally {
            cap.close();
            tryCompare(cap, "visible", false);
            AppController.saveCaptureDraft(owner, before, cap._draftKey);
        }
    }

    function test_one_line_input_makes_the_meeting() {
        const cap = make('import TodoCpp; EventCapture { }');
        const day = new Date();
        day.setDate(day.getDate() + 440);
        day.setHours(0, 0, 0, 0);
        cap.openAt({ date: day, start: 9, end: 10 });
        tryVerify(() => cap.opened);
        let made = "";
        cap.created.connect((id) => made = id);
        const input = findChild(cap.contentItem, "event-capture-input");
        input.text = "capture probe 14:00 for 30 min every 2 weeks";
        compare(cap.parsed.title, "capture probe");
        compare(cap.parsed.start, 14);
        compare(cap.parsed.end, 14.5);
        compare(cap.parsed.rule, "FREQ=WEEKLY;INTERVAL=2");
        verify(findChild(cap.contentItem, "event-capture-repeat").visible);
        cap.submit();
        tryVerify(() => made.length > 0);
        const ev = AppController.eventById(made);
        compare(ev.title, "capture probe");
        compare(ev.rrule, "FREQ=WEEKLY;INTERVAL=2");
        AppController.deleteEvent(made);
    }

    // F3-EYES-17: the one-line input says how to commit and how to leave,
    // as quick capture does.
    function test_one_line_input_names_its_keys() {
        const cap = make('import TodoCpp; EventCapture { }');
        cap.openAt({ date: new Date(), start: 9, end: 10 });
        tryVerify(() => cap.opened);
        const row = findChild(cap.contentItem, "event-capture-keys-hint");
        verify(row !== null && row.visible, "no key hint row");
        compare(row.text, I18n.t("event.capture.hints"));
        compare(findChild(cap.contentItem, "event-capture-save").keyHint, AppController.keyText("Enter"));
        compare(findChild(cap.contentItem, "event-capture-edit").keyHint, AppController.keyText("Ctrl+Enter"));
        verify(row.height > 0);
        cap.close();
    }

    // IDIOT-CAL-11: a meeting past midnight ends on the next day instead of
    // being cut at 24:00.
    function test_one_line_input_keeps_an_overnight_end() {
        const cap = make('import TodoCpp; EventCapture { }');
        const day = new Date();
        day.setDate(day.getDate() + 445);
        day.setHours(0, 0, 0, 0);
        cap.openAt({ date: day, start: 9, end: 10 });
        tryVerify(() => cap.opened);
        const input = findChild(cap.contentItem, "event-capture-input");
        input.text = "overnight probe 22:00-01:00";
        compare(cap.parsed.start, 22);
        compare(cap.parsed.end, 1);
        verify(!!cap.parsed.endDate, "ends the next day");
        compare(cap.parsed.endDate.getDate(), new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1).getDate());
        input.text = "overnight probe 23:00 for 2h";
        compare(cap.parsed.start, 23);
        compare(cap.parsed.end, 1);
        let made = "";
        cap.created.connect((id) => made = id);
        cap.submit();
        tryVerify(() => made.length > 0);
        const ev = AppController.eventById(made);
        compare(ev.end, 1);
        compare(Qt.formatDate(ev.endDate, "yyyy-MM-dd"),
                Qt.formatDate(new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1), "yyyy-MM-dd"));
        AppController.deleteEvent(made);
    }

    // Typing in the attendee field offers contacts; Enter takes the highlighted
    // one and leaves the caret ready for the next name. The trailing separator
    // is not saved.
    function test_attendee_suggestions_from_contacts() {
        const draft = AppController.newPersonDraft();
        draft._isNew = true;
        draft.id = "";
        draft.name = "Zeltser Quinn";
        draft.state = "idle";
        AppController.savePerson(draft);
        let pid = "";
        const cands = AppController.pingCandidates();
        for (let i = 0; i < cands.length; ++i)
            if (cands[i].name === "Zeltser Quinn") pid = cands[i].personId;
        verify(pid.length > 0, "probe person not saved");

        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForDraft(AppController.newEventDraft(10, new Date()));
        const att = findChild(ed, "event-attendees");
        const sug = findChild(ed, "event-attendee-suggest");
        verify(att !== null && sug !== null);

        att.forceActiveFocus();
        verify(!sug.isOpen, "Tab through an empty field must not add people");
        att.text = "zelt";
        att.cursorPosition = 4;
        tryVerify(() => sug.isOpen, 1000, "no suggestions for a contact's name");
        compare(sug.items[0].name, "Zeltser Quinn");

        keyClick(Qt.Key_Return);
        compare(att.text, "Zeltser Quinn, ");
        compare(att.cursorPosition, att.text.length);
        compare(ed._draft().attendees, "Zeltser Quinn");

        ed.close();
        AppController.deletePerson(pid);
    }

    function test_the_page_and_call_have_distinct_destinations() {
        const ed = make('import TodoCpp; EventEditor { width: 470; height: 480 }');
        const d = AppController.newEventDraft(10, new Date());
        d.id = "sub:probe:private-room";
        d.title = "Sprint sync";
        d.imported = true;
        d.url = "https://docs.example.invalid/agendas/";
        d.conferenceUrl = "https://video.example.invalid/session/";
        d.joinUrl = d.conferenceUrl;
        ed.showForDraft(d);
        tryVerify(() => ed.opened);
        const call = findChild(ed, "event-call");
        const page = findChild(ed, "event-page-url");
        const join = findChild(ed, "event-join");
        compare(call.text, d.conferenceUrl);
        compare(join.target, call.text);
        verify(join.activeFocusOnTab);
        compare(join.Accessible.name, I18n.t("event.join") + " · " + d.conferenceUrl);
        compare(page.text, d.url);
        verify(call.readOnly && page.readOnly);
        verify(findChild(ed, "event-document").visible);
        ed.close();
    }

    function test_local_room_edit_keeps_the_event_page_and_reopens() {
        const ed = make('import TodoCpp; EventEditor { width: 470; height: 480 }');
        const d = AppController.newEventDraft(10, new Date());
        d.title = "Calendar links";
        d.url = "https://docs.example.invalid/spec";
        d.conferenceUrl = "https://video.example.invalid/first";
        AppController.saveEvent(d);
        try {
            ed.showForId(d.id);
            const next = "https://video.example.invalid/new";
            findChild(ed, "event-call").text = next;
            ed.flush();
            compare(AppController.meetingJoinUrl(d.id), next);
            compare(findChild(ed, "event-join").target, next);
            ed.close();
            ed.showForId(d.id);
            compare(findChild(ed, "event-page-url").text, d.url);
            compare(findChild(ed, "event-call").text, next);
        } finally {
            ed.close();
            AppController.deleteEvent(d.id);
        }
    }

    // APP-118: a meeting from a calendar link opens read-only — no field takes
    // input, Delete is gone, and the join link is there.
    function test_a_subscription_meeting_opens_read_only() {
        const ed = make('import TodoCpp; EventEditor { }');
        const d = AppController.newEventDraft(10, new Date());
        d.id = "sub:probe:meeting-1";
        d.title = "Sprint sync";
        d.url = "https://talk.example.com/j/123";
        ed.showForDraft(d);
        tryVerify(() => ed.opened);
        verify(ed.readOnly);
        verify(findChild(ed, "event-saved").text.length > 0);
        verify(findChild(ed, "event-title").readOnly);
        verify(findChild(ed, "event-agenda").readOnly);
        verify(!findChild(ed, "event-delete").visible);
        verify(findChild(ed, "event-join").visible);
        verify(findChild(ed, "event-external").visible);
        verify(!findChild(ed, "event-source-permission").visible);
        verify(!findChild(ed, "event-source-confirm").visible);
        verify(!AppController.submitCalendarAction(d.id, "", "accepted", ""));
        verify(!findChild(ed, "event-reminder").enabled);
        verify(!findChild(ed, "event-repeat").enabled);
        verify(!findChild(ed, "event-profile").enabled);
        findChild(ed, "event-attendees").forceActiveFocus();
        verify(!findChild(ed, "event-attendee-suggest").isOpen);
        ed.close();
    }

    // An open meeting must re-read the source on the subscription signal even
    // when the event id is unchanged. An unused read is elided by qmlcachegen.
    function test_open_meeting_refreshes_its_source() {
        const saved = AppController.appSettingsJson;
        const ed = make('import TodoCpp; EventEditor { }');
        const d = AppController.newEventDraft(10, new Date());
        d.id = "sub:changedsource:meeting";
        d.title = "Calendar handover";
        try {
            AppController.appSettingsJson = JSON.stringify({ calendars: { subscriptions: [
                { id: "changedsource", name: "Original", kind: "link", auto: false } ] } });
            ed.showForDraft(d);
            tryVerify(() => ed.opened);
            compare(ed.sourceCalendar, "Original");
            compare(ed.external.kind, "link");
            AppController.appSettingsJson = JSON.stringify({ calendars: { subscriptions: [
                { id: "changedsource", name: "Renamed", kind: "caldav" } ] } });
            AppController.setCalendarSubscriptionAuto("changedsource", false);
            compare(ed.external.kind, "caldav");
            compare(ed.sourceCalendar, "Renamed");
            verify(ed.readOnly && !ed.external.writeEnabled);
            verify(!findChild(ed, "event-source-confirm").visible);
        } finally {
            ed.close();
            AppController.appSettingsJson = saved;
        }
    }

    function test_an_own_event_is_editable() {
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForDraft(AppController.newEventDraft(10, new Date()));
        tryVerify(() => ed.opened);
        verify(!ed.readOnly);
        verify(!findChild(ed, "event-title").readOnly);
        verify(findChild(ed, "event-delete").visible);
        compare(findChild(ed, "event-saved").text, I18n.t("event.saved"));
        ed.close();
    }

    // IDIOT-CAL-2: a generated occurrence carries the master's id, which is
    // stored, so the editor took it for an override and never asked the
    // scope; a Repeat change became a one-off and was lost.
    function _series(title, offset) {
        const day = new Date();
        day.setDate(day.getDate() + offset);
        day.setHours(0, 0, 0, 0);
        const ev = AppController.newEventDraft(9, day);
        ev.title = title;
        ev.end = 10;
        ev.date = day;
        ev.rrule = "FREQ=DAILY;COUNT=5";
        AppController.saveEvent(ev);
        const third = new Date(day);
        third.setDate(third.getDate() + 2);
        const occ = AppController.eventOccurrences(third, third).filter(o => o.title === title);
        compare(occ.length, 1);
        return { ev: ev, occ: occ[0] };
    }
    function test_renaming_from_an_old_viewer_zone_never_sends_the_stale_clock_or_other_fields() {
        const s = tc._series("travelling title", 507);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            // Simulate the open panel before the system's zone notification.
            const oldDay = new Date(s.occ.date);
            oldDay.setDate(oldDay.getDate() - 1);
            ed.showForOccurrence(Object.assign({}, s.occ, { date: oldDay, start: 23, end: 24 }));
            verify(AppController.updateEventDetails(s.ev.id, { location: "Room 2", reminderMinutes: 45 }));
            findChild(ed, "event-title").text = "Updated after sleep";
            ed.flush();
            const saved = AppController.eventSeriesMaster(s.ev.id);
            compare(saved.title, "Updated after sleep");
            compare(Qt.formatDate(saved.date, "yyyy-MM-dd"), Qt.formatDate(s.ev.date, "yyyy-MM-dd"));
            compare(saved.start, 9);
            compare(saved.end, 10);
            compare(saved.rrule, s.ev.rrule);
            compare(saved.location, "Room 2");
            compare(saved.reminderMinutes, 45);
        } finally {
            ed.close();
            AppController.deleteEvent(s.ev.id);
        }
    }

    function test_viewer_zone_change_reprojects_the_open_slot_and_keeps_pending_notes() {
        const d = new Date(2031, 9, 21);
        const ev = AppController.newEventDraft(14, d);
        ev.title = "Handoff across zones";
        ev.tz = "America/New_York";
        ev.rrule = "FREQ=WEEKLY;COUNT=4";
        AppController.saveEvent(ev);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            const saved = AppController.eventSeriesMaster(ev.id);
            const slot = new Date(saved.date);
            slot.setDate(slot.getDate() + 7);
            const current = AppController.resolveEventOccurrence(ev.id, slot);
            verify(!!current.id);
            const oldDay = new Date(current.date);
            oldDay.setDate(oldDay.getDate() - 1);
            ed.showForOccurrence(Object.assign({}, current, {
                date: oldDay, endDate: current.date, start: 23.5, end: 0.5
            }));
            const agenda = findChild(ed, "event-agenda");
            agenda.text = "Review deployment";
            AppController.calendarTimeZoneChanged();
            compare(Qt.formatDate(ed.pickedDate, "yyyy-MM-dd"), Qt.formatDate(current.date, "yyyy-MM-dd"));
            compare(ed.startHour, current.start);
            compare(ed.endHour, current.end);
            compare(Qt.formatDate(ed.originalDate, "yyyy-MM-dd"), Qt.formatDate(current.occurrenceDate, "yyyy-MM-dd"));
            compare(agenda.text, "Review deployment");
            ed.close();
            const result = AppController.eventSeriesMaster(ev.id);
            compare(result.notes, "Review deployment");
            compare(result.date, saved.date);
            compare(result.start, saved.start);
            compare(result.end, saved.end);
            compare(result.tz, saved.tz);
        } finally {
            ed.close();
            AppController.deleteEvent(ev.id);
        }
    }

    function test_clock_change_dismisses_an_old_time_proposal_without_losing_the_pending_title() {
        const s = tc._series("travel during review", 519);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            ed.showForOccurrence(s.occ);
            findChild(ed, "event-title").text = "Keep this title";
            compare(ed.applyWhen("14:30-15:30"), "");
            verify(ed.scopePrompt.opened);
            AppController.calendarTimeZoneChanged();
            tryCompare(ed.scopePrompt, "visible", false);
            compare(ed.startHour, 9);
            compare(ed.endHour, 10);
            const saved = AppController.eventSeriesMaster(s.ev.id);
            compare(saved.title, "Keep this title");
            compare(saved.start, 9);
            compare(saved.end, 10);
        } finally {
            ed.close();
            AppController.deleteEvent(s.ev.id);
        }
    }
    function test_zone_change_prompts_and_escape_restores_the_original_clock() {
        const s = tc._series("zone consent", 501);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForOccurrence(s.occ);
        const zone = ed.tz;
        ed.setZone("America/New_York");
        tryVerify(() => ed.scopePrompt.opened);
        ed.scopePrompt.close();
        tryCompare(ed, "tz", zone);
        compare(AppController.eventSeriesMaster(s.ev.id).tz, zone);
        ed.close();
        AppController.deleteEvent(s.ev.id);
    }

    function test_cancelled_zone_change_keeps_the_agenda_typed_before_autosave() {
        const s = tc._series("zone and agenda", 502);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            ed.showForOccurrence(s.occ);
            findChild(ed, "event-agenda").text = "Discuss rollback";
            ed.setZone("America/New_York");
            verify(ed.scopePrompt.opened);
            ed.scopePrompt.close();
            tryCompare(ed, "tz", s.occ.tz);
            ed.close();
            ed.showForId(s.ev.id);
            compare(findChild(ed, "event-agenda").text, "Discuss rollback");
            compare(ed.tz, s.occ.tz);
            compare(ed.startHour, 9);
            compare(ed.endHour, 10);
        } finally {
            ed.close();
            AppController.deleteEvent(s.ev.id);
        }
    }

    function test_leaving_during_scope_review_saves_only_text_in_the_original_series() {
        const s = tc._series("switch from", 505);
        const next = tc._series("switch to", 510);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            ed.showForOccurrence(s.occ);
            findChild(ed, "event-title").text = "Revised before switching";
            compare(ed.applyWhen("14:00-15:30"), "");
            verify(ed.scopePrompt.opened);
            ed.showForOccurrence(next.occ);
            tryCompare(ed.scopePrompt, "visible", false);
            compare(ed.eventId, next.ev.id);
            compare(findChild(ed, "event-title").text, next.ev.title);
            ed.close();
            const saved = AppController.eventSeriesMaster(s.ev.id);
            compare(saved.title, "Revised before switching");
            compare(saved.start, 9);
            compare(saved.end, 10);
            compare(AppController.eventSeriesMaster(next.ev.id).title, next.ev.title);
        } finally {
            ed.close();
            AppController.deleteEvent(s.ev.id);
            AppController.deleteEvent(next.ev.id);
        }
    }

    function test_refused_series_move_still_saves_the_edited_title() {
        // Moving the 1st and 31st forward by one day has no single monthly rule.
        const day = new Date(2032, 0, 1);
        const ev = AppController.newEventDraft(9, day);
        ev.title = "Month boundary";
        ev.end = 10;
        ev.rrule = "FREQ=MONTHLY;BYMONTHDAY=1,31;COUNT=4";
        AppController.saveEvent(ev);
        const ed = make('import TodoCpp; EventEditor { }');
        try {
            const occ = AppController.eventOccurrences(day, day).find(o => o.id === ev.id);
            verify(!!occ);
            ed.showForOccurrence(occ);
            findChild(ed, "event-title").text = "Edited at the boundary";
            ed.pickedDate = ed.pickedEndDate = new Date(2032, 0, 2);
            ed.startHour = 14;
            ed.endHour = 15;
            ed._save("time");
            verify(ed.scopePrompt.opened);
            ed.scopePrompt.answer("all");
            compare(ed.startHour, 9);
            ed.close();
            const saved = AppController.eventSeriesMaster(ev.id);
            compare(saved.title, "Edited at the boundary");
            compare(saved.date.getDate(), 1);
            compare(saved.start, 9);
            compare(saved.end, 10);
            compare(saved.rrule, ev.rrule);
        } finally {
            ed.close();
            AppController.deleteEvent(ev.id);
        }
    }

    function test_override_keeps_identity_when_a_different_meeting_has_the_same_title_and_start() {
        const s = tc._series("two exact names", 514);
        const other = AppController.newEventDraft(9, s.occ.date);
        other.title = s.ev.title;
        other.end = 10;
        AppController.saveEvent(other);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForOccurrence(s.occ);
        ed._save("time");
        tryVerify(() => ed.scopePrompt.opened);
        ed.scopePrompt.answer("this");
        verify(ed.eventId !== other.id);
        compare(AppController.eventById(ed.eventId).masterId, s.ev.id);
        ed.close();
        AppController.deleteEvent(other.id);
        AppController.deleteEvent(s.ev.id);
    }

    function test_a_generated_occurrence_asks_the_scope_for_a_rule_change() {
        const s = tc._series("scope probe series", 460);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForOccurrence(s.occ);
        verify(ed._generated, "an occurrence the series made");
        ed.setRepeat("weekly");
        verify(ed.scopePrompt.opened, "the this / following / all question");
        ed.scopePrompt.answer("all");
        compare(AppController.eventSeriesMaster(s.ev.id).rrule.indexOf("FREQ=WEEKLY") >= 0, true);
        ed.close();
        AppController.deleteEvent(s.ev.id);
    }
    // IDIOT-CAL-1: opened on its own day, Delete asks the scope; Esc keeps
    // the series.
    function test_delete_on_an_occurrence_asks_the_scope() {
        const s = tc._series("delete scope probe", 470);
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForOccurrence(s.occ);
        compare(Qt.formatDate(ed.pickedDate, "yyyy-MM-dd"), Qt.formatDate(s.occ.occurrenceDate, "yyyy-MM-dd"));
        ed.deleteEvent();
        verify(ed.scopePrompt.opened);
        ed.scopePrompt.close();
        verify(AppController.eventById(s.ev.id).id === s.ev.id, "cancel keeps the series");
        ed.close();
        AppController.deleteEvent(s.ev.id);
    }
}
