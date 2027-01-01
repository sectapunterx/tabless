// The estimate in the ticket's card (dogfood 2026-10-20, item 19): a chip in
// the property row ("7ч 30м / 10ч", story points apart), a popover under it
// on click, Enter on the chip or E, Jira's units, nothing sent anywhere; and a
// quiet line on the board card, in the warning colour over the estimate.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "Estimate"
    when: windowShown
    visible: true
    width: 1400
    height: 860

    Item { id: host; width: 1400; height: 860 }
    Component {
        id: cardComp
        TaskCard { width: 300 }
    }
    property string importedProfile: ""
    property string homeProfile: ""

    function cleanup() {
        if (tc.importedProfile.length > 0) {
            AppController.activeProfileId = tc.homeProfile;
            AppController.deleteProfile(tc.importedProfile);
            tc.importedProfile = "";
        }
        AppController.clearPendingUndo();
    }
    function importTicket(estimate, estimateMinutes) {
        tc.homeProfile = AppController.activeProfileId;
        const meta = { status: "To Do", column: "todo" };
        if (estimate) meta.remoteDetails = { estimate: estimate };
        AppController.importProfileFromJson(JSON.stringify({ profile: {
            id: "est-" + Date.now(), name: "Estimate", color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }],
            tasks: [{ id: "ES-1", title: "estimate ticket", status: "todo", priority: "P2",
                      estimateMinutes: estimateMinutes,
                      externalId: "PAY-412", externalProvider: "jira",
                      externalUrl: "https://jira.example.invalid/browse/PAY-412",
                      externalMeta: meta }] } }), true);
        tc.importedProfile = AppController.activeProfileId;
        verify(tc.importedProfile !== tc.homeProfile, "the import did not open its profile");
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), m.roleOf("title")) === "estimate ticket") return m.data(m.index(i, 0), m.roleOf("id"));
        fail("the ticket was not imported");
        return "";
    }
    function make() {
        const doc = createTemporaryQmlObject('import TodoCpp; TaskDocument { anchors.fill: parent }', host);
        verify(doc !== null);
        return doc;
    }
    // The sheet slides in: a click before it settles lands beside.
    function settled() { wait(Theme.durMove + 100); }
    function within(item, anc) {
        for (let p = item; p; p = p.parent) if (p === anc) return true;
        return false;
    }
    function fmt(m) { return AppController.formatDuration(m, "jira"); }
    function popupOf(doc) { return findChild(doc, "estimate-popup"); }
    function openedPopup(doc) {
        const p = popupOf(doc);
        verify(p !== null, "no estimate popover");
        tryVerify(() => p.opened, 3000, "the popover did not open");
        const input = findChild(p.contentItem, "estimate-input");
        tryVerify(() => input.activeFocus, 1000, "the field has no keyboard");
        return p;
    }
    // Latin keys are typed; QtTest has no key for a Cyrillic letter, so a
    // Russian duration goes into the field as text.
    function typeIn(p, text) {
        const input = findChild(p.contentItem, "estimate-input");
        input.selectAll();
        keyClick(Qt.Key_Delete);
        if (/[^ -~]/.test(text)) { input.insert(0, text); return; }
        for (let i = 0; i < text.length; i++) keyClick(text[i]);
    }

    function test_the_chip_reads_from_the_trackers_estimate() {
        const id = importTicket({ original: 36000, remaining: 9000, spent: 27000, points: 3 }, 0);
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => chip.visible, 1000, "no estimate chip on an estimated ticket");
        compare(chip.value, fmt(450) + " / " + fmt(600));
        // «C · тише»: words, no icon ("Оценка 7ч 30м / 10ч").
        compare(chip.key.toLowerCase(), I18n.t("capture.estimate").toLowerCase());
        const sp = findChild(doc, "task-doc-points");
        verify(sp.visible, "no story points chip");
        compare(sp.value, "3 sp");
        // Read only: the tracker's estimate is not made mine.
        compare(AppController.taskById(id).estimateMinutes, 0);
        doc.close();
    }

    function test_mine_wins_and_over_the_estimate_warns() {
        const id = importTicket({ original: 36000, spent: 27000 }, 360);
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => chip.visible, 1000);
        compare(chip.value, fmt(450) + " / " + fmt(360) + " · +" + fmt(90));
        compare(chip.valueColor, Theme.warning);
        doc.close();
    }

    function test_nothing_to_say_shows_nothing() {
        const id = importTicket(null, 0);
        const doc = make();
        doc.open(id);
        wait(50);
        verify(!findChild(doc, "task-doc-estimate").visible, "an empty estimate chip");
        verify(!findChild(doc, "task-doc-points").visible);
        doc.close();
    }

    // E (openEstimate, as Main runs it): the popover with the field filled,
    // spent as "Jira … ", the units of the site; Enter saves mine and the
    // keyboard goes back to the chip.
    function test_e_opens_it_and_enter_saves_mine() {
        const id = importTicket({ original: 36000, spent: 18000 }, 0);
        const doc = make();
        doc.open(id);
        doc.focusDocument();
        doc.openEstimate();
        const p = openedPopup(doc);
        const input = findChild(p.contentItem, "estimate-input");
        compare(input.text, fmt(600));
        compare(findChild(p.contentItem, "estimate-spent").text, fmt(300));
        compare(findChild(p.contentItem, "estimate-left").text, fmt(300));
        verify(findChild(p.contentItem, "estimate-units").text.indexOf("Jira") >= 0);
        verify(findChild(p.contentItem, "estimate-local-only").text.indexOf("Jira") >= 0, "it does not say the estimate stays here");
        typeIn(p, "1d 3h");
        keyClick(Qt.Key_Return);
        tryVerify(() => !p.opened, 1000, "Enter did not close it");
        compare(AppController.taskById(id).estimateMinutes, 660);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => tc.within(doc.Window.activeFocusItem, chip), 1000, "the keyboard did not come back to the chip");
        verify(!AppController.trackerWriteEnabled("jira"), "tracker writes are off by default");
        doc.close();
    }

    // Enter as it came: the tracker's estimate is not copied into mine.
    function test_enter_on_the_prefill_keeps_it_the_trackers() {
        const id = importTicket({ original: 36000 }, 0);
        const doc = make();
        doc.open(id);
        doc.openEstimate();
        const p = openedPopup(doc);
        keyClick(Qt.Key_Return);
        tryVerify(() => !p.opened, 1000);
        compare(AppController.taskById(id).estimateMinutes, 0);
        doc.close();
    }

    function test_estimate_has_a_mouse_action_and_confirming_one_conflict_never_overwrites_a_newer_edit() {
        const id = importTicket({ original: 36000, spent: 7200, remaining: 1800 }, 0);
        const doc = make();
        doc.open(id);
        doc.openEstimate();
        const p = openedPopup(doc);
        settled();
        compare(findChild(p.contentItem, "estimate-left").text, fmt(30));
        typeIn(p, "2h");
        const apply = findChild(p.contentItem, "estimate-save");
        function editElsewhere(minutes) {
            const task = AppController.taskById(id);
            task._originalId = id;
            task.estimateMinutes = minutes;
            verify(AppController.saveTask(task));
        }
        editElsewhere(75);
        keyClick(Qt.Key_Return);
        tryCompare(p, "_other", 75);
        compare(AppController.taskById(id).estimateMinutes, 75);
        editElsewhere(90);
        waitForRendering(apply);
        mouseClick(apply, apply.width / 2, apply.height / 2);
        tryCompare(p, "_other", 90);
        compare(findChild(p.contentItem, "estimate-input").text, "2h");
        compare(AppController.taskById(id).estimateMinutes, 90);
        mouseClick(apply, apply.width / 2, apply.height / 2);
        tryCompare(p, "visible", false);
        compare(AppController.taskById(id).estimateMinutes, 120);
        AppController.undo();
        tryVerify(() => AppController.taskById(id).estimateMinutes === 90);
        doc.close();
    }

    function test_esc_cancels_and_junk_is_not_saved() {
        const id = importTicket({ original: 36000 }, 0);
        const doc = make();
        doc.open(id);
        doc.openEstimate();
        let p = openedPopup(doc);
        typeIn(p, "soon");
        keyClick(Qt.Key_Return);
        verify(p.opened, "a duration it could not read closed the popover");
        verify(findChild(p.contentItem, "estimate-error").visible, "no word on what was wrong");
        compare(AppController.taskById(id).estimateMinutes, 0);
        typeIn(p, "3h");
        verify(!findChild(p.contentItem, "estimate-error").visible, "the error outlived the edit");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !p.opened, 1000, "Esc did not close it");
        compare(AppController.taskById(id).estimateMinutes, 0);
        verify(doc.opened, "Esc went through to the document and closed it");
        doc.close();
    }

    // Enter on the chip opens it too; a local task gets it from + property.
    function test_enter_on_the_chip_and_a_local_task() {
        const id = importTicket({ original: 3600 }, 0);
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => chip.visible, 1000);
        chip.focusChip();
        keyClick(Qt.Key_Return);
        const p = openedPopup(doc);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !p.opened, 1000);
        doc.close();

        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "estimate local probe";
        AppController.saveTask(d);
        const local = d.id;
        const doc2 = make();
        doc2.open(local);
        verify(!findChild(doc2, "task-doc-estimate").visible);
        doc2.openEstimate();
        const p2 = openedPopup(doc2);
        verify(findChild(doc2, "task-doc-estimate").visible, "the chip did not come out for the popover");
        typeIn(p2, "1н 2д");
        keyClick(Qt.Key_Return);
        tryVerify(() => !p2.opened, 1000);
        compare(AppController.taskById(local).estimateMinutes, 7 * 8 * 60);
        AppController.deleteTask(local);
        doc2.close();
    }

    // ── Acceptance 2026-10-20 (idiot test): the popover takes the keyboard
    // on every way in. Opened from "+ свойство", "1.5h" and Enter went
    // into the body behind it and the popover stayed open. Each path: the
    // caret starts in the body, the keys are typed, Enter saves 90 minutes
    // and the body is left as it was.
    function localTask(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        d.desc = "body stays";
        AppController.saveTask(d);
        return d.id;
    }
    function test_pending_estimate_and_unsubmitted_input_stay_with_the_original_card() {
        const first = localTask("first estimate owner");
        const second = localTask("second estimate owner");
        const doc = make();
        doc.open(first);
        verify(!doc.estimatePopup && !popupOf(doc));
        doc.openEstimate();
        const popup = doc.estimatePopup;
        verify(popup);
        // The property menu has one event turn to release the keyboard.
        // Closing and reopening in that turn must cancel the pending action.
        doc.close();
        doc.open(first, true);
        wait(0);
        verify(!popup.visible && !findChild(doc, "task-doc-estimate").visible);
        tryCompare(findChild(doc, "task-doc-title"), "activeFocus", true);

        doc.openEstimate();
        compare(openedPopup(doc), popup);
        typeIn(popup, "4h");
        doc.open(second, true);
        tryCompare(popup, "visible", false);
        tryCompare(findChild(doc, "task-doc-title"), "activeFocus", true);
        compare(AppController.taskById(first).estimateMinutes, 0);
        compare(AppController.taskById(second).estimateMinutes, 0);
        doc.openEstimate();
        compare(openedPopup(doc), popup);
        compare(findChild(popup.contentItem, "estimate-input").text, "");
        keyClick(Qt.Key_Escape);
        tryCompare(popup, "visible", false);
        verify(doc.opened && !findChild(doc, "task-doc-estimate").visible);
        doc.close();
        AppController.deleteTask(first);
        AppController.deleteTask(second);
    }
    function caretInBody(doc) {
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        tryVerify(() => tc.within(doc.Window.activeFocusItem, body), 1000, "the caret is not in the body");
        return body;
    }
    // Typed as keys, Enter and all, then what it left behind.
    function typeAndEnter(doc, id, body, bodyBefore) {
        const p = popupOf(doc);
        tryVerify(() => p.opened, 1000, "the popover did not open");
        const input = findChild(p.contentItem, "estimate-input");
        // The keyboard is the field's and its text is selected, so typing
        // replaces it.
        tryVerify(() => input.activeFocus, 3000, "the field has no keyboard: " + doc.Window.activeFocusItem);
        compare(input.selectedText, input.text, "the text is not selected");
        for (const ch of "1.5h") keyClick(ch);
        verify(tc.within(doc.Window.activeFocusItem, p.contentItem), "a key left the popover: " + doc.Window.activeFocusItem);
        compare(input.text, "1.5h");
        keyClick(Qt.Key_Return);
        tryVerify(() => !p.opened, 1000, "Enter did not close it");
        compare(AppController.taskById(id).estimateMinutes, 90);
        body.flush();
        compare(body.source.text, bodyBefore, "keys went into the body");
        compare(AppController.taskById(id).desc, "body stays");
        tryVerify(() => tc.within(doc.Window.activeFocusItem, findChild(doc, "task-doc-estimate")), 1000,
                  "the keyboard did not come back to the chip");
    }

    function test_from_the_property_menu_the_field_has_the_keyboard() {
        const id = localTask("estimate via menu");
        const doc = make();
        doc.open(id);
        const body = caretInBody(doc);
        const before = body.source.text;
        const add = findChild(doc, "task-doc-add");
        settled();
        mouseClick(add);
        const menu = findChild(doc, "task-doc-add-menu");
        tryVerify(() => menu.opened, 1000, "+ property did not open");
        let row = null;
        for (let i = 0; i < menu.count; i++)
            if (menu.itemAt(i) && menu.itemAt(i).text === I18n.t("taskdoc.add.estimate")) row = menu.itemAt(i);
        verify(row !== null, "no Estimate row");
        // The menu arrives with an animation: a click before it settles can
        // land beside the row on a slow runner (CI Windows, 2026-10-21).
        wait(Theme.durPop + 150);
        mouseClick(row);
        typeAndEnter(doc, id, body, before);
        AppController.deleteTask(id);
        doc.close();
    }

    function test_from_the_property_menu_by_keys() {
        const id = localTask("estimate via menu keys");
        const doc = make();
        doc.open(id);
        const body = caretInBody(doc);
        const before = body.source.text;
        const add = findChild(doc, "task-doc-add");
        add.focusChip();
        keyClick(Qt.Key_Return);
        const menu = findChild(doc, "task-doc-add-menu");
        tryVerify(() => menu.opened, 1000, "+ property did not open");
        for (let i = 0; i < menu.count; i++)
            if (menu.itemAt(i) && menu.itemAt(i).text === I18n.t("taskdoc.add.estimate")) menu.currentIndex = i;
        keyClick(Qt.Key_Return);
        typeAndEnter(doc, id, body, before);
        AppController.deleteTask(id);
        doc.close();
    }

    function test_a_click_on_the_chip_gives_the_field_the_keyboard() {
        const id = localTask("estimate via click");
        const doc = make();
        doc.open(id);
        const t = AppController.taskById(id);
        t._originalId = id;
        t.estimateMinutes = 30;
        AppController.saveTask(t);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => chip.visible, 1000);
        compare(chip.value, AppController.formatDuration(30, ""), "nothing spent: the chip says only the estimate");
        const body = caretInBody(doc);
        const before = body.source.text;
        // Laid out first: the user clicks what is drawn.
        waitForRendering(doc);
        mouseClick(chip);
        typeAndEnter(doc, id, body, before);
        AppController.deleteTask(id);
        doc.close();
    }

    function test_enter_on_the_chip_and_e_give_the_field_the_keyboard() {
        const id = localTask("estimate via enter");
        const doc = make();
        doc.open(id);
        // E / Alt+E: Main runs openEstimate() with the caret in the body.
        const body = caretInBody(doc);
        const before = body.source.text;
        doc.openEstimate();
        typeAndEnter(doc, id, body, before);
        // Enter on the chip (where the keyboard now is): Esc gives it back.
        const chip = findChild(doc, "task-doc-estimate");
        keyClick(Qt.Key_Return);
        const p = popupOf(doc);
        tryVerify(() => p.opened && findChild(p.contentItem, "estimate-input").activeFocus, 1000);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !p.opened, 1000);
        tryVerify(() => tc.within(doc.Window.activeFocusItem, chip), 1000, "Esc did not give the keyboard to the chip");
        AppController.deleteTask(id);
        doc.close();
    }

    // Item 2: with nothing spent the chip and the board card say only the
    // estimate, and the meta's Время line spells it the same way.
    function test_nothing_spent_shows_only_the_estimate() {
        const id = importTicket(null, 90);
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-estimate");
        tryVerify(() => chip.visible, 1000);
        compare(chip.value, fmt(90));
        const line = findChild(doc, "task-doc-time-line");
        tryVerify(() => line.visible, 1000, "no time line");
        // "оценка 1ч 30м": the chip's spelling, and no "всего 0м".
        compare(line.text, I18n.t("local.card.estimate").arg(fmt(90)));
        doc.close();

        const card = cardComp.createObject(host, { task: { id: "EC-3", title: "only estimate", status: "todo", priority: "P2",
                                                            labels: [], checklist: ({}), estimateMinutes: 90, trackedSeconds: 0,
                                                            ticket: ({ provider: "jira", key: "PAY-1" }) } });
        compare(findChild(card, "tc-effort").text, fmt(90));
        card.destroy();
    }

    function test_the_board_card_line() {
        const plain = cardComp.createObject(host, { task: { id: "EC-0", title: "no estimate", status: "todo", priority: "P2",
                                                             labels: [], ticket: ({}), checklist: ({}) } });
        verify(!findChild(plain, "tc-effort").visible, "a line on a card with no estimate");
        plain.destroy();

        const card = cardComp.createObject(host, { task: { id: "EC-1", title: "estimated", status: "todo", priority: "P2",
                                                            labels: [], checklist: ({}), estimateMinutes: 0, trackedSeconds: 1800,
                                                            ticket: ({ provider: "jira", key: "PAY-412", originalMinutes: 600, spentMinutes: 420 }) } });
        const line = findChild(card, "tc-effort");
        verify(line.visible);
        compare(line.text, fmt(450) + " / " + fmt(600));
        compare(line.color, Theme.textMuted);
        card.destroy();

        const over = cardComp.createObject(host, { task: { id: "EC-2", title: "over", status: "todo", priority: "P2",
                                                            labels: [], checklist: ({}), estimateMinutes: 480, trackedSeconds: 0,
                                                            ticket: ({ provider: "jira", key: "PAY-398", spentMinutes: 720 }) } });
        const overLine = findChild(over, "tc-effort");
        compare(overLine.text, fmt(720) + " / " + fmt(480) + " · +" + fmt(240));
        compare(overLine.color, Theme.warning);
        over.destroy();
    }
}
