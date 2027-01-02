// The two-line task card (APP-179): at rest a card is its title and one line
// of key, date and priority; under the cursor it opens the first line of its
// description, its checklist and the quieter facts. It never shows people
// or a branch: heap shows the tasks assigned to me.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CalmCard"
    when: windowShown
    visible: true
    width: 420
    height: 500

    Item { id: host; anchors.fill: parent }

    Component {
        id: cardComp
        TaskCard { width: 300 }
    }

    // These cases are about the compact card (the quiet style's); the
    // detailed one keeps its first description line at rest (APP-281 A1).
    function init() { Style.setFlag("cardDensity", "compact"); }
    function cleanup() { Style.apply("bold"); }

    function dayFromToday(n) {
        const t = AppController.today;
        return new Date(t.getFullYear(), t.getMonth(), t.getDate() + n);
    }

    function make(fields, props) {
        const task = Object.assign({
            id: "CALM-1", title: "Calm card probe", desc: "First line of the description.\nSecond line.",
            priority: "P2", status: "todo", labels: [], ticket: ({}),
            checklist: ({ total: 4, done: 1 })
        }, fields || {});
        const o = cardComp.createObject(host, Object.assign({ task: task }, props || {}));
        verify(o !== null);
        return o;
    }

    function texts(item, out) {
        if (!item) return out;
        if (item.text !== undefined && typeof item.text === "string" && item.visible) out.push(item.text);
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) texts(kids[i], out);
        return out;
    }

    function test_no_people_and_no_branch_even_under_the_cursor() {
        const card = make({
            branch: "feat/calm-secret-branch",
            prState: "open", prNumber: 7,
            ticket: ({ provider: "github", key: "#77", url: "https://example.invalid/77",
                       assignee: "Calm Assignee Person", assignees: ["Calm Assignee Person"],
                       reporter: "Calm Reporter Person", commentCount: 3 })
        }, { cursored: true });
        tryVerify(function () { return findChild(card, "tc-details").height > 0; }, 2000);
        const all = texts(card, []).join("\n");
        verify(all.indexOf("calm-secret-branch") < 0, "the card shows the branch:\n" + all);
        verify(all.indexOf("Calm Assignee Person") < 0, "the card shows the assignee:\n" + all);
        verify(all.indexOf("Calm Reporter Person") < 0, "the card shows a person:\n" + all);
        card.destroy();
    }

    function test_the_date_is_red_only_when_overdue() {
        const cases = [
            { days: -3, red: true },
            { days: 0, red: false },
            { days: 1, red: false },
            { days: 2, red: false }
        ];
        for (let i = 0; i < cases.length; i++) {
            const c = cases[i];
            const card = make({ deadline: dayFromToday(c.days) });
            const due = findChild(card, "tc-due");
            verify(due.visible, "no date for " + c.days);
            compare(Qt.colorEqual(due.color, Theme.danger), c.red,
                    "due in " + c.days + " day(s): " + due.text + " " + due.color);
            card.destroy();
        }
        // Done work is never overdue.
        const done = make({ status: "done", deadline: dayFromToday(-3) });
        verify(!findChild(done, "tc-due").visible);
        done.destroy();
    }

    function test_plan_is_not_a_deadline_and_only_the_deadline_can_be_late() {
        const then = dayFromToday(-3);
        then.setHours(15, 30, 0, 0);
        const card = make({ scheduledAt: then, scheduledHasTime: true });
        const plan = findChild(card, "tc-scheduled");
        const due = findChild(card, "tc-due");
        const marker = findChild(card, "tc-date-icon");
        tryVerify(() => plan.visible && plan.width > 100);
        verify(!due.visible);
        compare(marker.name, "calendar");
        compare(plan.text, I18n.t("list.plan").arg(I18n.fmtDate(then, "dayMonth") + " " + I18n.fmtTime(then)));
        card.task = Object.assign({}, card.task, { deadline: then, dueAt: then, dueHasTime: true });
        tryVerify(() => due.visible && !plan.visible);
        compare(marker.name, "flag");
        verify(due.overdue);
        compare(card._scheduleMore, "");
        verify(!findChild(card, "tc-scheduled-more"), "a compact card built its hidden details");
        card.cursored = true;
        compare(findChild(card, "tc-scheduled-more").label, "");
        card.destroy();
    }

    function test_separate_plan_survives_same_day_and_identical_times_share_a_label() {
        const plan = dayFromToday(0);
        const end = dayFromToday(0);
        plan.setHours(10, 0, 0, 0);
        end.setHours(17, 0, 0, 0);
        const card = make({ scheduledAt: plan, scheduledHasTime: true,
                            deadline: end, dueAt: end, dueHasTime: true }, { cursored: true, width: 360 });
        const due = findChild(card, "tc-due");
        const extra = findChild(card, "tc-scheduled-more");
        const today = I18n.t("task.due.today") + " ";
        tryCompare(due, "text", I18n.t("list.due").arg(today + I18n.fmtTime(end)));
        tryVerify(() => extra.visible);
        compare(extra.text, I18n.t("list.plan").arg(today + I18n.fmtTime(plan)));
        card.task = Object.assign({}, card.task, { scheduledAt: end });
        tryCompare(due, "text", I18n.t("list.sameDate").arg(today + I18n.fmtTime(end)));
        verify(!extra.visible);
        card.task = Object.assign({}, card.task, { scheduledHasTime: false });
        tryVerify(() => extra.visible);
        compare(extra.text, I18n.t("list.plan").arg(I18n.t("task.due.today")));
        card.destroy();
    }

    function test_reuse_loads_only_the_visible_task_facts() {
        mouseMove(host, host.width - 1, host.height - 1);
        const card = make({ desc: "", checklist: ({}) });
        const plain = card.task;
        verify(!findChild(card, "tc-meta"));
        verify(!findChild(card, "tc-has-notes"));
        verify(!findChild(card, "tc-plan-step"));
        verify(!findChild(card, "mr-dot-ci"));
        verify(!findChild(card, "tc-quick-done"));

        card.task = Object.assign({}, plain, {
            deadline: dayFromToday(2), scheduledAt: dayFromToday(1), local: { notes: true }
        });
        verify(findChild(card, "tc-due").visible);
        verify(!findChild(card, "tc-scheduled").visible);
        verify(findChild(card, "tc-has-notes"));
        card.task = Object.assign({}, plain, { id: "CALM-2" });
        tryVerify(() => !findChild(card, "tc-meta") && !findChild(card, "tc-has-notes"));
        compare(card._scheduleMore, "");

        card.task = Object.assign({}, plain, { isTiming: true });
        verify(findChild(card, "tc-timer").visible);
        card.task = Object.assign({}, plain, { recurrence: "daily" });
        verify(findChild(card, "tc-repeat-mark").visible);
        verify(!findChild(card, "tc-timer").visible);
        card.task = plain;
        tryVerify(() => !findChild(card, "tc-meta"));
        card.destroy();
    }

    function test_first_hover_has_a_target_without_moving_the_card() {
        mouseMove(host, host.width - 1, host.height - 1);
        const card = make();
        const actions = findChild(card, "tc-quick-actions");
        tryVerify(() => card.height > 0 && actions.height > 0);
        const before = [card.height, actions.x, actions.y, actions.height];
        mouseMove(card, card.width / 2, card.height / 2);
        if (!card.hovered) {
            card.destroy();
            skip("no synthetic hover on this platform");
        }
        const toggle = findChild(card, "tc-quick-details");
        verify(toggle && toggle.visible && toggle.enabled);
        verify(toggle.width > 0 && toggle.height > 0);
        compare([card.height, actions.x, actions.y, actions.height], before);
        mouseClick(toggle);
        tryVerify(() => card.detailsOpen);
        card.destroy();
    }

    function test_priority_has_colour_only_for_p0_and_p1() {
        const p = ["P0", "P1", "P2", "P3"];
        for (let i = 0; i < p.length; i++) {
            const card = make({ priority: p[i] });
            const pri = findChild(card, "tc-priority");
            // R3-030: P0 and P1 in the signal colours, P2/P3 blank on every
            // card, compact or detailed.
            if (i < 2) {
                verify(pri.visible);
                verify(Qt.colorEqual(pri.color, Theme.priorityInk(p[i])), p[i] + " " + pri.color);
            } else {
                verify(!pri.visible, p[i] + " shows on a compact card");
                Style.setFlag("cardDensity", "detailed");
                verify(!pri.visible, p[i] + " shows on a detailed card");
                Style.setFlag("cardDensity", "compact");
            }
            card.destroy();
        }
    }

    function test_at_rest_the_card_is_title_and_one_line() {
        const card = make({ deadline: dayFromToday(4) });
        const details = findChild(card, "tc-details");
        wait(Theme.durPop + 50);
        compare(details.visible, false, "details open at rest");
        verify(findChild(card, "tc-title").visible);
        verify(findChild(card, "tc-meta").visible);
        verify(findChild(card, "tc-key").visible);
        // Three lines at most (APP-262).
        compare(findChild(card, "tc-title").maximumLineCount, 3);
        compare(findChild(card, "tc-alerts").visible, false, "an alerts row with nothing to say");
        card.destroy();
    }

    function test_details_open_under_the_keyboard_cursor() {
        // Keyboard selection previews the details without the pointer.
        mouseMove(host, host.width - 1, host.height - 1);
        const card = make({});
        const details = findChild(card, "tc-details");
        const excerpt = findChild(card, "tc-excerpt");
        const check = findChild(card, "tc-checklist");
        verify(!findChild(card, "tc-badge"));
        verify(!findChild(card, "tc-ci-chip"));
        verify(!findChild(card, "tc-dashed"));
        const rest = card.height;
        card.cursored = true;
        const chip = findChild(card, "tc-ci-chip");
        verify(!!chip);
        tryVerify(function () { return details.visible && details.height > 0; }, 2000, "details did not open");
        tryVerify(function () { return excerpt.visible && check.visible; }, 2000);
        compare(excerpt.text.indexOf("Second line"), -1, "only the first line of the description");
        compare(check.text, "1/4");
        tryVerify(function () { return card.height > rest; }, 2000, "the card did not grow");
        card.cursored = false;
        tryVerify(function () { return !details.visible; }, 2000, "details did not close");
        card.cursored = true;
        compare(findChild(card, "tc-ci-chip"), chip, "returning with the keyboard rebuilt the same controls");
        card.destroy();
    }

    function test_tab_previews_hover_stays_put_and_the_chevron_expands() {
        const card = make({});
        const details = findChild(card, "tc-details");
        card.forceActiveFocus();
        tryVerify(function () { return details.visible && details.height > 0; }, 2000, "Tab focus did not open the details");
        card.focus = false;
        host.forceActiveFocus();
        tryVerify(function () { return !details.visible; }, 2000);
        const rest = card.height;
        mouseMove(card, card.width / 2, card.height / 2);
        if (!card.hovered) skip("no synthetic hover on this platform");
        wait(700);
        compare(card.height, rest);
        verify(!card.detailsOpen);
        const toggle = findChild(card, "tc-quick-details");
        verify(toggle.visible);
        mouseClick(toggle);
        tryVerify(() => details.visible && details.height > 0);
        mouseMove(host, host.width - 1, host.height - 1);
        wait(300);
        verify(card.detailsOpen);
        mouseMove(toggle, toggle.width / 2, toggle.height / 2);
        mouseClick(toggle);
        tryVerify(() => !details.visible, 2000, "the second click collapses");
        card.destroy();
    }

    function test_nothing_to_open_stays_closed() {
        const card = make({ desc: "", checklist: ({}) }, { cursored: true });
        wait(Theme.durPop + 50);
        compare(findChild(card, "tc-details").visible, false, "an empty details block opened");
        card.destroy();
    }
}
