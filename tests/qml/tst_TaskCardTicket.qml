// TaskCard, ticket half (HEAP-117). A mirrored issue has to look like one:
// provider badge, tracker key in place of the synthetic heap id, and
// open-in-browser. A locally-created task shows none of it.
//
// The card is instantiated directly with a `task` object rather than driven
// through a sync, so nothing here touches a provider or the task model.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskCardTicket"
    when: windowShown
    visible: true
    width: 420
    height: 400

    Item { id: host; anchors.fill: parent }

    // Cursored: the badge and the counts are details now (APP-179), shown
    // under the cursor, and the card's resting face is title + one line.
    Component {
        id: cardComp
        TaskCard { width: 360; cursored: true }
    }

    function make(taskObj) {
        const o = cardComp.createObject(host, { task: taskObj });
        verify(o !== null);
        return o;
    }

    function ghTicket() {
        return {
            id: "github-1234",
            title: "Fix the crash",
            desc: "steps",
            priority: "P1",
            status: "todo",
            labels: [],
            ticket: {
                provider: "github",
                key: "#1234",
                url: "https://github.com/acme/web/issues/1234",
                assignee: "ada",
                author: "grace",
                project: "acme/web",
                commentCount: 4
            }
        };
    }

    function localTask() {
        return {
            id: "LTE-2700",
            title: "Write the thing",
            priority: "P2",
            status: "todo",
            labels: [],
            ticket: ({})
        };
    }

    function find(card, name) {
        return findChild(card, name);
    }

    function test_parent_link_and_optional_step() {
        const t = ghTicket();
        t.ticket = { provider: "jira", key: "PAY-484", details: {
            parent: { key: "PAY-482", summary: "Protect payments", issueType: "Task" }
        } };
        t.checklist = { next: "Verify retries", nextId: "c1", total: 4, done: 2 };
        const card = make(t);
        card.cursored = false;
        const link = find(card, "tc-parent-link");
        verify(link.visible);
        compare(find(card, "tc-relation").text, "PAY-482 · Protect payments");
        compare(find(card, "tc-source").name, "jira");
        compare(find(card, "tc-progress-count").text, "2/4");
        verify(!findChild(card, "tc-plan-step"), "the disabled next step was instantiated");
        card.showNextStep = true;
        verify(find(card, "tc-plan-step").visible);
        waitForRendering(card);
        const title = find(card, "tc-title");
        const step = find(card, "tc-plan-step");
        const source = find(card, "tc-header");
        const parentRow = find(card, "tc-parent");
        // Compare in card coordinates: the source is nested in an adaptive footer.
        verify(title.mapToItem(card, 0, title.height).y <= step.mapToItem(card, 0, 0).y);
        verify(step.mapToItem(card, 0, step.height).y <= source.mapToItem(card, 0, 0).y);
        verify(source.mapToItem(card, 0, source.height).y <= parentRow.mapToItem(card, 0, 0).y);
        const requests = [];
        let opened = false;
        card.clicked.connect(() => { opened = true; });
        card.parentRequested.connect(open => requests.push(open));
        mouseClick(link);
        compare(requests, [false]);
        mouseDoubleClickSequence(link);
        compare(requests[requests.length - 1], true);
        verify(!opened);
        link.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(requests[requests.length - 1], true);
        // The same delegate can represent a task without a parent next.
        // Its old link must leave the focus chain and return on a new parent.
        card.task = ghTicket();
        tryVerify(() => !find(card, "tc-parent-link"));
        card.task = t;
        tryVerify(() => !!find(card, "tc-parent-link"));
        const nextLink = find(card, "tc-parent-link");
        verify(nextLink.visible && nextLink.enabled);
        nextLink.forceActiveFocus(Qt.TabFocusReason);
        const previous = requests.length;
        keyClick(Qt.Key_Return);
        compare(requests.length, previous + 1);
        compare(requests[requests.length - 1], true);
        keyClick(Qt.Key_Enter);
        compare(requests.length, previous + 2);
        compare(requests[requests.length - 1], true);
        keyClick(Qt.Key_Space);
        compare(requests.length, previous + 3);
        compare(requests[requests.length - 1], false);
        verify(!opened);
        card.destroy();
    }

    // HEAP-117's headline: a GitHub-synced card shows a GitHub badge and #1234.
    function test_a_clock_never_disappears_when_the_key_and_date_share_a_line() {
        const lang = AppController.language;
        const t = ghTicket();
        t.ticket = { provider: "jira", key: "PAY-211" };
        const at = new Date(AppController.today);
        at.setHours(17, 0, 0, 0);
        const card = make(t);
        const foot = find(card, "tc-foot");
        try {
            for (const language of ["ru", "en"]) {
                AppController.language = language;
                for (const field of ["due", "plan"]) {
                    const stamp = field === "due"
                        ? {deadline: at, dueAt: at, dueHasTime: true}
                        : {scheduledAt: at, scheduledHasTime: true};
                    card.task = Object.assign({}, t, stamp);
                    const caption = find(card, field === "due" ? "tc-due" : "tc-scheduled");
                    let stacked = false;
                    let paired = false;
                    for (let w = 194; w <= 346; w += 8) {
                        card.width = Theme.px(w);
                        waitForRendering(card, 250);
                        paired = paired || foot.paired;
                        stacked = stacked || !foot.paired;
                        verify(caption.visible && !caption.truncated && caption.text.includes(I18n.fmtTime(at)),
                               language + " " + field + " at " + w + " px lost time: " + caption.text);
                    }
                    verify(stacked && paired, "both date placements were exercised");
                }
            }
        } finally {
            card.destroy();
            AppController.language = lang;
        }
    }

    function test_long_ticket_keeps_the_number_and_preserves_the_whole_address() {
        const ticket = ghTicket();
        const key = "core/backend/billing/platform/payments/gateway#1234";
        ticket.ticket.displayKey = key;
        const card = make(ticket);
        card.width = Theme.px(208);
        const item = find(card, "tc-key");
        const button = find(card, "tc-key-copy");
        tryCompare(item, "text", "…/gateway#1234");
        waitForRendering(card);
        compare(item.fullKey, key);
        verify(button.tip.indexOf(key) >= 0);
        const base = item.mapToItem(card, 0, 0);
        verify(base.x >= 0 && base.x + item.width <= card.width);
        const initial = card.height;
        mouseMove(card, Math.round(card.width / 2), 8);
        waitForRendering(card);
        compare(card.height, initial);
        compare(item.text, "…/gateway#1234");
        card.width = Theme.px(142);
        tryCompare(find(card, "tc-title"), "maximumLineCount", 4);
        tryVerify(() => !item.truncated && /#1234$/.test(item.text));
        compare(item.fullKey, key);
        verify(button.tip.indexOf(key) >= 0);
        card.width = Theme.px(532);
        tryCompare(item, "text", key);
        tryVerify(() => !item.abbreviated && !item.truncated);
        card.destroy();
    }

    function test_github_card_shows_badge_and_hash_key() {
        const card = make(ghTicket());
        const badge = find(card, "tc-badge");
        verify(badge !== null, "no provider badge");
        verify(badge.visible, "the badge is hidden on a synced card");

        const key = find(card, "tc-key");
        verify(key !== null);
        compare(key.text, "#1234", "the card shows the heap id instead of the tracker key");

        const comments = find(card, "tc-comments");
        verify(comments !== null && comments.visible, "no comment count");
        card.destroy();
    }

    // …and a purely local card shows no provider badge and no ticket chips.
    function test_local_card_shows_no_ticket_chrome() {
        const card = make(localTask());
        verify(!find(card, "tc-badge").visible, "a local card grew a provider badge");
        verify(!find(card, "tc-comments").visible);
        // The heap id is what a local card is known by.
        compare(find(card, "tc-key").text, "LTE-2700");
        card.destroy();
    }

    // -1 is "the provider did not say", which is not "no comments"; neither is
    // worth a chip, and neither may render as "💬 -1".
    function test_comment_chip_hidden_when_unknown_or_zero() {
        const unknown = ghTicket();
        unknown.ticket.commentCount = -1;
        const a = make(unknown);
        verify(!find(a, "tc-comments").visible, "rendered an unknown comment count");
        a.destroy();

        const none = ghTicket();
        none.ticket.commentCount = 0;
        const b = make(none);
        verify(!find(b, "tc-comments").visible);
        b.destroy();
    }

    // heap mirrors the issues assigned to you, so the assignee would only
    // ever be your own name: the card does not show it.
    function test_card_does_not_show_the_assignee() {
        const card = make(ghTicket());
        compare(find(card, "tc-assignee"), null, "the card grew an assignee chip again");
        card.destroy();
    }

    // Open-in-browser and copy-link belong to a ticket, not to a local task.
    // The card builds its menu on first use, and a Menu builds its items
    // lazily, so it has to be made and opened before they exist.
    function menuItem(card, name) {
        const menu = card.contextMenu();
        verify(menu !== null, "the card has no context menu");
        compare(menu.objectName, "tc-menu");
        menu.open();
        const item = findChild(menu, name);
        verify(item !== null, "no menu item named " + name);
        return item;
    }

    // Audit 2026-09-30 (TASKS-4): every card used to own its 13-item menu, so
    // a list of N cards built N menus nobody opened. The menu now exists only
    // once asked for, is reused after that, and a pooled delegate releases it.
    function test_menu_is_built_only_when_asked_for() {
        const card = make(localTask());
        compare(findChild(card, "tc-menu"), null, "a fresh card built its context menu up front");
        const menu = card.contextMenu();
        verify(menu !== null);
        compare(findChild(card, "tc-menu"), menu);
        compare(card.contextMenu(), menu, "a second right-click built a second menu");
        card.releaseMenu();
        tryVerify(() => findChild(card, "tc-menu") === null, 1000, "releaseMenu() kept the menu");
        verify(card.contextMenu() !== null, "the menu could not be rebuilt after a release");
        card.destroy();
    }

    // A real right-click still opens it.
    function test_right_click_opens_the_menu() {
        const card = make(localTask());
        mouseClick(card, card.width / 2, 10, Qt.RightButton);
        const menu = findChild(card, "tc-menu");
        verify(menu !== null, "right-click built no menu");
        tryVerify(() => menu.opened, 1000, "right-click did not open the menu");
        menu.close();
        card.destroy();
    }

    function test_menu_offers_open_only_for_a_ticket() {
        const ticketCard = make(ghTicket());
        verify(menuItem(ticketCard, "tc-menu-open").visible, "a ticket has no open-in-tracker item");
        verify(menuItem(ticketCard, "tc-menu-copylink").visible);
        ticketCard.destroy();

        const local = make(localTask());
        verify(!menuItem(local, "tc-menu-open").visible, "a local task was offered open-in-tracker");
        verify(!menuItem(local, "tc-menu-copylink").visible);
        local.destroy();
    }

    // An issue title is written by whoever filed it. Text defaults to AutoText,
    // which renders HTML — and an <img> in it fetches from the network.
    function test_tracker_text_is_never_rendered_as_markup() {
        const t = ghTicket();
        t.title = "<img src='http://example.invalid/x.png'> title";
        t.desc = "<b>bold</b>";
        const card = make(t);
        let checked = 0;
        // The whole tree: the description sits in the details under the
        // cursor (APP-179), a few levels down.
        (function walk(it) {
            if (!it) return;
            if (it instanceof Text && it.text === t.title) {
                compare(it.textFormat, Text.PlainText, "tracker text is rendered as markup");
                checked++;
            }
            const kids = it.children || [];
            for (let i = 0; i < kids.length; i++) walk(kids[i]);
        })(card);
        verify(checked >= 1, "did not find the title to check");
        // The description's line is drawn (APP-313) from escaped text: the
        // tracker's tags are shown as characters, never read as tags.
        card.cursored = true;
        const excerpt = findChild(card, "tc-excerpt");
        tryVerify(function () { return excerpt.visible; }, 2000, "the description line did not show");
        verify(excerpt.text.indexOf("<b>bold") < 0, "the tracker's <b> reached the text as a tag: " + excerpt.text);
        verify(excerpt.text.indexOf("&lt;b&gt;bold") >= 0, "the tracker's text is not there escaped: " + excerpt.text);
        card.destroy();
    }
}
