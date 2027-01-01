// Who wrote a tracker comment (dogfood 2026-10-23, Comments sheet, in the
// quiet look of Redo-Sheet-Quiet): the name, the address (else "@login" in
// the code face), the date on the right, and a round picture — the initials
// on one quiet grey for everyone while there is no picture. No card; mine a
// faint tint. The comments are put in as read; no tracker is asked.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TrackerCommentAuthors"
    when: windowShown
    visible: true
    width: 700
    height: 600

    Item { id: host; width: 700; height: 600 }

    function make(comments) {
        const c = createTemporaryQmlObject('import TodoCpp; TaskTrackerComments { width: 600 }', host);
        verify(c !== null);
        // A ticket no task has: nothing is read or asked for.
        c.taskId = "no-such-ticket";
        c._cached = { comments: comments, total: comments.length };
        return c;
    }
    function test_bot_summary_opens_the_whole_comment_and_keeps_the_next_author() {
        const body = "Reviewers\n" + "- @reviewer\n".repeat(12) + "Last reviewer";
        const comments = make([
            {author: "Review Bot", login: "review-bot", body, createdAt: new Date()},
            {author: "Eve", login: "eve", body: "I can review this.", createdAt: new Date()}
        ]);
        comments._all = true;
        const row = findChild(comments, "task-doc-comment-0");
        const toggle = findChild(row, "task-doc-comment-expand-0");
        tryVerify(() => toggle.visible && !row.expanded && !!row.longPreview);
        verify(!findChild(row, "task-doc-comment-body"));
        toggle.clicked();
        tryVerify(() => !!findChild(row, "task-doc-comment-body"));
        verify(findChild(row, "task-doc-comment-body").text.includes("Last reviewer"));
        toggle.clicked();
        tryCompare(row, "expanded", false);
        compare(findChild(findChild(comments, "task-doc-comment-1"), "task-doc-comment-author").text, "Eve");
        comments.folded = true;
        tryCompare(comments, "visible", false);
        compare(comments.total, 2);
        comments.folded = false;
        tryVerify(() => !!findChild(comments, "task-doc-comment-1"));
    }

    function test_name_login_and_initials() {
        const at = new Date(2026, 9, 21, 18, 4);
        const c = make([
            { author: "Pavel Babushkin", login: "p.babushkin", createdAt: at, url: "https://jira.example.invalid/browse/X-1", body: "one" },
            { author: "Павел Байбаков", login: "", createdAt: at, url: "", body: "two" },
            { author: "Pavel Babushkin", login: "p.babushkin", createdAt: at, url: "", body: "three", avatar: "" }
        ]);
        c._all = true;
        waitForRendering(c);
        const first = findChild(c, "task-doc-comment-0");
        verify(first !== null);
        compare(findChild(first, "task-doc-comment-author").text, "Pavel Babushkin");
        const login = findChild(first, "task-doc-comment-login");
        verify(login.visible);
        compare(login.text, "@p.babushkin");
        compare(login.font.family, Theme.fontMono);
        const date = findChild(first, "task-doc-comment-date");
        verify(date.visible && date.text.length > 0);
        verify(date.text.includes(I18n.fmtTime(at)));
        verify(date.mapToItem(first, 0, 0).x > login.mapToItem(first, 0, 0).x, "the date is not after the name");
        // No picture: the initials, on the quiet grey.
        compare(findChild(first, "task-doc-comment-initials").text, "PB");
        verify(!findChild(first, "task-doc-comment-avatar-pic").visible);

        const second = findChild(c, "task-doc-comment-1");
        compare(findChild(second, "task-doc-comment-initials").text, "ПБ");
        verify(!findChild(second, "task-doc-comment-login").visible, "no login, no bare @");

        // One grey for everyone («C · тише»: no colour per person).
        const third = findChild(c, "task-doc-comment-2");
        compare(String(third.avatarFill), String(first.avatarFill));
        compare(String(second.avatarFill), String(first.avatarFill));
        compare(String(first.avatarFill), String(Theme.panel3));
    }

    // The address after the name, dim, and no @login beside it (it is
    // mostly the same); on a narrow card the address goes, the name stays.
    function test_email_in_place_of_the_login() {
        const c = make([{ author: "Pavel Babushkin", login: "p.babushkin", email: "pavel.babushkin@corp.example",
                          createdAt: new Date(2026, 9, 21, 18, 4), url: "https://jira.example.invalid/browse/X-1", body: "one" }]);
        waitForRendering(c);
        const card = findChild(c, "task-doc-comment-0");
        const email = findChild(card, "task-doc-comment-email");
        verify(email.visible);
        compare(email.text, "pavel.babushkin@corp.example");
        compare(email.elide, Text.ElideMiddle);
        compare(String(email.color), String(Theme.textMuted));
        verify(!findChild(card, "task-doc-comment-login").visible, "the login is not shown beside the address");
        verify(email.x > findChild(card, "task-doc-comment-author").x);

        c.width = Theme.px(312);
        waitForRendering(c);
        verify(email.visible, "the second line frees space for the address");
        verify(email.mapToItem(card, email.width, 0).x <= card.width + 1);
        c.width = 230;
        waitForRendering(c);
        verify(!email.visible, "the address gave way first");
        compare(findChild(card, "task-doc-comment-author").text, "Pavel Babushkin");
        verify(findChild(card, "task-doc-comment-author").width > 0, "the name stays");
    }

    // An @login in a comment and a Ctrl+click on the author: nobody known by
    // it, so the offer to add them comes filled in from the comment.
    function test_unknown_author_offers_a_filled_in_contact() {
        const c = make([{ author: "Zed Unknownson", login: "z.unknownson", email: "zed@nowhere.example", createdAt: new Date(),
                         url: "", body: "x", parts: [{ image: false, text: "ask [@z.unknownson](person:z.unknownson)" }] }]);
        waitForRendering(c);
        const body = findChild(findChild(c, "task-doc-comment-0"), "task-doc-comment-body");
        verify(body.text.indexOf("person:z.unknownson") >= 0);
        const pos = body.positionToRectangle(7);
        compare(body.linkAt(pos.x + 1, pos.y + pos.height / 2), "person:z.unknownson");
        mouseClick(body, pos.x + 1, pos.y + pos.height / 2);
        tryVerify(() => c._personEditor !== null, 1500, "no offer to add them");
        tryCompare(c._personEditor, "opened", true);
        compare(c._personEditor.draft.name, "Zed Unknownson");
        compare(c._personEditor.draft.login, "z.unknownson");
        compare(c._personEditor.draft.email, "zed@nowhere.example");
        verify(c._personEditor.isNew);
        c._personEditor.close();
        tryCompare(c._personEditor, "opened", false);

        // A plain click on the name opens nothing; Ctrl+click offers them.
        const name = findChild(findChild(c, "task-doc-comment-0"), "task-doc-comment-author-open");
        mouseClick(name);
        wait(50);
        verify(!c._personEditor.opened);
        mouseClick(name, name.width / 2, name.height / 2, Qt.LeftButton, Qt.ControlModifier);
        tryCompare(c._personEditor, "opened", true);
        c._personEditor.close();
    }

    // A picture not stored (missing file): the initials stay.
    function test_missing_picture_keeps_initials() {
        const c = make([{ author: "Ann", login: "ann", createdAt: new Date(), url: "", body: "x", avatar: "attachments/doesnotexist" }]);
        waitForRendering(c);
        const card = findChild(c, "task-doc-comment-0");
        const picture = findChild(card, "task-doc-comment-avatar-pic");
        const initials = findChild(card, "task-doc-comment-initials");
        // The asynchronous loader can still be queued on a busy runner.
        // The author must be recognisable both during the wait and on error.
        verify(initials.visible && !picture.visible);
        compare(initials.text, "A");
        tryCompare(picture, "status", Image.Error, 15000);
        verify(initials.visible && !picture.visible);
        compare(initials.text, "A");
    }

    // No cards; mine a faint tint to tell "me" from "them".
    function test_mine_has_a_faint_tint() {
        const c = make([{ author: "Me", login: "me", mine: true, createdAt: new Date(), url: "", body: "x" },
                        { author: "You", login: "you", createdAt: new Date(), url: "", body: "y" }]);
        waitForRendering(c);
        compare(String(findChild(c, "task-doc-comment-0").color), String(Theme.taskCommentMine));
        compare(findChild(c, "task-doc-comment-1").color.a, 0, "a card around someone else's comment");
        verify(Theme.taskCommentMine.a > 0 && Theme.taskCommentMine.a < 0.1, "mine is more than a tint");
    }

    // No network, clipboard, browser or task data. The stand-in records
    // individual reads and the exact message that crossed the publish gate.
    Component {
        id: fakeComponent
        QtObject {
            property string activeProfileId: "work"
            property string account: "payments"
            property string address: "https://jira.example.test/browse/PAY-211"
            property var appSettings: ({integrations:{jira:{connected:true,profileId:"work"}}})
            property var disabledTrackers: []
            property var pausedFeatures: []
            property bool allowed: false
            property int mrRevision: 0
            property var cache: ({})
            property bool stale: false
            property var requests: []
            property var drafts: ({})
            property var published: []
            property string route: ""
            property string copied: ""
            property var contacts: []
            property string direct: ""
            property string openedContact: ""
            function personIdForAuthor(login, email, name, task) { return direct; }
            function trackerAuthorOptions(task, login, email, name) { return {scope: account, choices: contacts}; }
            function openPersonCard(id) { openedContact = id; }
            signal activeProfileChanged()
            signal aboutToChangeActiveNote()
            signal ticketCommentPosted(string id, bool sent, string message)
            signal trackerImagesChanged()
            signal ticketCommentsLoaded(string id, var comments, string error)
            signal ticketCommentPageLoaded(string id, int cursor, var page, string error)
            function taskById(id) { return {externalProvider:"jira",externalUrl:address}; }
            function taskTrackerConnection(id) { return {active:activeProfileId === "work"}; }
            function taskInput(id, field) {
                return {taskId:id,field:field,owner:account,kind:"issue",address:address,
                    value:drafts[activeProfileId + "." + id] || ""};
            }
            function saveTaskInput(id, original, value) {
                if (original.owner !== account || original.taskId !== id || original.address !== address) return false;
                drafts[activeProfileId + "." + id] = value;
                ++mrRevision;
                return true;
            }
            function ticketComments(id) { return cache; }
            function ticketCommentsStale(id) { return stale; }
            function fetchTicketComments(id, cursor) { requests = requests.concat([cursor]); }
            function canPostTicketComment(id) { return allowed; }
            function postingTicketComment(id) { return false; }
            function ticketCommentPreview(id) {
                if (!allowed) return {};
                return {key:account + "." + id,profile:activeProfileId,account:account,url:address,head:"",body:taskInput(id,"comment").value};
            }
            function postTicketComment(id, payload) { published = published.concat([payload]); }
            function clearTaskCommentDraft(id) { saveTaskInput(id,taskInput(id,"comment"),""); }
            function copyCommentDraft(id) { copied = taskInput(id,"comment").value; }
            function trackerSettingsRequested(provider, row) { route = provider + "|" + row; }
        }
    }
    function makeFixture(type) {
        const box = createTemporaryQmlObject("import TodoCpp; " + type + " { width: 540; trackerName: \"Jira\" }", host);
        box.api = createTemporaryObject(fakeComponent, box);
        if (type === "TaskCommentDraft") {
            box.providerId = "jira";
            box.ticketKey = "PAY-211";
        }
        box.taskId = "pay";
        return box;
    }

    function test_shared_login_requires_an_explicit_contact() {
        const c = make([
            {author:"Anna One", login:"anna", email:"one@example.test", body:"one"},
            {author:"Anna Two", login:"anna", email:"two@example.test", body:"two"},
            {author:"Anna Two", login:"anna", email:"two@example.test", body:"three"}
        ]);
        verify(!findChild(c, "comment-author-choose"));
        c.openMention("ANNA");
        const choose = findChild(c, "comment-author-choose");
        tryCompare(choose, "opened", true);
        verify(c._personEditor === null);
        const picker = findChild(choose, "comment-author-list");
        compare(picker.count, 2);
        compare(picker.currentIndex, -1);
        const open = findChild(choose, "comment-author-open");
        verify(!open.enabled);
        picker.currentIndex = 1;
        open.clicked();
        tryVerify(() => c._personEditor && c._personEditor.opened);
        compare(c._personEditor.draft.email, "two@example.test");
        c._personEditor.close();
    }

    function test_weak_matches_offer_separate_contacts_and_check_for_replacements() {
        const c = makeFixture("TaskTrackerComments");
        const fake = c.api;
        const existing = {id:"local-anna", author:"Anna Lee", role:"QA", email:"", login:""};
        fake.contacts = [existing];
        fake.cache = {comments:[{author:"Anna Lee", login:"anna", body:"Hello"}]};
        c.reload();
        verify(!findChild(c, "comment-author-choose"));
        const choose = () => {
            c.openAuthor("anna", "anna@work.example", "Anna Lee");
            tryVerify(() => !!c._authorChoice && c._authorChoice.opened);
            return c._authorChoice;
        };
        const pick = choose();
        compare(fake.openedContact, "");
        verify(!c._personEditor);
        const open = findChild(pick, "comment-author-open");
        verify(open.enabled);
        fake.contacts = [Object.assign({}, existing, {email:"other@example.test"})];
        open.clicked();
        tryVerify(() => !c._authorChoice && !findChild(c, "comment-author-choose"));
        compare(fake.openedContact, "", "do not open a changed contact");
        fake.contacts = [existing];
        findChild(choose(), "comment-author-open").clicked();
        tryCompare(fake, "openedContact", "local-anna");
        fake.openedContact = "";
        findChild(choose(), "comment-author-new").clicked();
        tryVerify(() => c._personEditor && c._personEditor.opened);
        compare(fake.openedContact, "");
        compare(c._personEditor.draft._trackerAuthorScope, fake.account);
        compare(c._personEditor.draft._editorOrigin, c.taskId);
        compare(c._personEditor.draft.email, "anna@work.example");
        c._personEditor.close();
        tryCompare(c._personEditor, "visible", false);
        fake.direct = "known-account";
        c.openAuthor("anna", "anna@work.example", "Anna Lee");
        compare(fake.openedContact, "known-account");
        verify(!c._authorChoice);
    }

    function test_changing_ticket_cancels_the_choice_of_contact() {
        const c = makeFixture("TaskTrackerComments");
        c.api.contacts = [{id:"local-anna", author:"Anna Lee", role:"QA", email:"", login:""}];
        c.openAuthor("anna", "anna@work.example", "Anna Lee");
        tryVerify(() => !!c._authorChoice && c._authorChoice.opened);
        c.taskId = "other";
        tryVerify(() => !c._authorChoice && !findChild(c, "comment-author-choose"));
        compare(c.api.openedContact, "");
        verify(!c._personEditor);
    }

    function test_failed_first_read_can_retry_and_older_pages_keep_different_authors() {
        const c = makeFixture("TaskTrackerComments");
        const fake = c.api;
        fake.stale = true;
        c.active = true;
        tryCompare(c, "_loading", true);
        fake.ticketCommentsLoaded("pay", {}, "VPN");
        verify(c.hasAny && c.visible && !!c._error);
        const refresh = findChild(c, "task-doc-comments-refresh");
        verify(refresh.visible && refresh.enabled);
        refresh.clicked();
        compare(fake.requests.length, 2);
        verify(!refresh.enabled);
        fake.stale = false;
        const one = {url:fake.address, login:"one", author:"One", body:"ack", createdAt:new Date()};
        const two = Object.assign({}, one, {login:"two", author:"Two"});
        fake.cache = {comments:[one],total:40,older:3,fetchedAt:new Date()};
        fake.ticketCommentsLoaded("pay", fake.cache, "");
        const more = findChild(c, "task-doc-comments-older");
        verify(more.visible);
        more.clicked();
        compare(fake.requests[2], 3);
        fake.ticketCommentPageLoaded("pay", 4, {comments:[two]}, "");
        compare(c._comments.length, 1);
        fake.ticketCommentPageLoaded("pay", 3, {}, "offline");
        verify(more.visible && more.enabled);
        verify(c._error.includes("offline"));
        more.clicked();
        fake.ticketCommentPageLoaded("pay", 3, {comments:[one,two],older:3}, "");
        compare(c._comments.length, 2);
        compare(c._comments[1].author, "Two");
        compare(c.older, 0);
        verify(!!c._error && refresh.visible);
        fake.cache = {};
        fake.activeProfileId = "home";
        fake.activeProfileChanged();
        compare(c._comments.length, 0);
        verify(!c.connected && !c.visible);
        fake.ticketCommentPageLoaded("pay", 3, {comments:[one]}, "");
        compare(c._comments.length, 0);
        compare(fake.requests.length, 4);
    }

    function test_posting_permission_is_visible_before_typing_and_never_grants_access() {
        const d = makeFixture("TaskCommentDraft");
        const hint = findChild(d, "task-doc-comment-access");
        const action = findChild(d, "task-doc-draft-settings");
        verify(!d.editor.visible && hint.visible && action.visible);
        verify(hint.message.includes(I18n.t("settings.trk.writeComments")));
        verify(hint.message.includes("Jira"));
        for (const width of [260, 540]) {
            d.width = width;
            tryVerify(() => {
                const end = action.mapToItem(hint, action.width, action.height);
                return hint.width === width && action.width > 0 && action.height > 0
                    && end.x <= hint.width && end.y <= hint.height;
            });
        }
        waitForPolish(action.parent);
        waitForRendering(action, 350);
        mouseClick(action);
        compare(d.api.route, "jira|int-write-comments-jira");
        verify(!d.writable && !d.confirming && !d.editor.visible);
        findChild(d, "task-doc-draft-start").clicked();
        verify(d.editor.visible && hint.visible);
        compare(d.editor.Accessible.description, hint.message);
        d.api.appSettings = {integrations:{jira:{connected:true,profileId:"work",writeComments:true}}};
        d.api.allowed = true;
        verify(!hint.visible && !action.visible);
        compare(d.editor.Accessible.description, "");
        compare(d.api.published.length, 0);
    }

    function test_copy_keeps_the_draft_without_a_dead_connection_or_permission_link() {
        const d = makeFixture("TaskCommentDraft");
        d._open = true;
        d.editor.text = "Keep this locally";
        d.account = {active:false, missing:true};
        d.api.appSettings = {integrations:{jira:{connected:false}}};
        const hint = findChild(d, "task-doc-comment-access");
        verify(hint.visible && !hint.button.visible);
        compare(hint.message, I18n.t("local.draft.copy").arg("Jira"));
        compare(d.editor.Accessible.description, hint.message);
        d.api.allowed = true;
        d.api.appSettings = {integrations:{jira:{connected:true, writeComments:true}}};
        verify(!d.writable && !hint.button.visible);
        compare(d.editor.text, "Keep this locally");
        compare(d.api.published.length, 0);
    }

    function test_connection_problems_take_priority_over_the_permission_switch() {
        const d = makeFixture("TaskCommentDraft");
        const hint = findChild(d, "task-doc-comment-access");
        d.api.appSettings = {integrations:{jira:{connected:true,profileId:"home"}}};
        verify(hint.message.includes(I18n.t("access.otherProfile").arg("Jira")));
        hint.button.clicked();
        compare(d.api.route, "jira|int-profile-jira");
        d.api.appSettings = {integrations:{jira:{connected:false}}};
        verify(hint.message.includes(I18n.t("access.disconnected").arg("Jira")));
        hint.button.clicked();
        compare(d.api.route, "jira|int-card-jira");
        compare(d.api.published.length, 0);
    }

    function test_posting_uses_the_actual_failure_for_this_tracker_only() {
        const d = makeFixture("TaskCommentDraft");
        const hint = findChild(d, "task-doc-comment-access");
        d.api.pausedFeatures = [{id:"edit:github",kind:"noAccess",status:403},
                                {id:"mrThreads",kind:"errors",status:503}];
        verify(hint.message.includes(I18n.t("settings.trk.writeComments")));
        d.api.pausedFeatures = [{id:"edit:jira",kind:"noAccess",status:403}];
        compare(hint.message, I18n.t("posting.denied").arg("Jira").arg(403) + " " + I18n.t("local.draft.stays"));
        hint.button.clicked();
        compare(d.api.route, "jira|int-card-jira");
        d.api.pausedFeatures = [{id:"sync:jira",kind:"errors",status:0}];
        compare(hint.message, I18n.t("posting.noResponse").arg("Jira") + " " + I18n.t("local.draft.stays"));
        d.api.pausedFeatures = [{id:"edit:jira",kind:"errors",status:503}];
        compare(hint.message, I18n.t("posting.error").arg("Jira").arg(503) + " " + I18n.t("local.draft.stays"));
        d.api.pausedFeatures = [];
        verify(hint.message.includes(I18n.t("settings.trk.writeComments")));
        compare(d.api.published.length, 0);
    }

    function test_comment_grant_does_not_unblock_filtered_tickets_or_closed_reviews() {
        const d = makeFixture("TaskCommentDraft");
        d._open = true;
        d.editor.text = "Keep this locally";
        const route = findChild(d, "task-doc-draft-settings");
        verify(route.visible);
        d.closedReview = true;
        const hint = findChild(d, "task-doc-comment-access");
        compare(hint.message, I18n.t("local.draft.closedReview"));
        verify(!route.visible);
        route.clicked();
        compare(d.api.route, "");
        d.api.allowed = true;
        d.askToSend();
        verify(!d.writable && !d.confirming && d.api.published.length === 0);
        d.api.allowed = false;
        d.closedReview = false;
        d.outsideFilter = true;
        compare(hint.message, I18n.t("local.draft.outsideFilter").arg("Jira"));
        verify(!route.visible);
        d.outsideFilter = false;
        d.gone = true;
        compare(hint.message, I18n.t("taskcard.gone.tip"));
        verify(!route.visible);
        d.gone = false;
        d.api.appSettings = {integrations:{jira:{connected:true,profileId:"work",writeComments:true}}};
        verify(!route.visible);
        d.api.disabledTrackers = ["jira"];
        verify(route.visible);
        route.clicked();
        compare(d.api.route, "jira|int-enable-jira");
        compare(d.api.drafts["work.pay"], "Keep this locally");
    }

    function test_permission_link_is_exact_and_archived_provider_preserves_its_draft() {
        const d = makeFixture("TaskCommentDraft");
        verify(!d.writable && d.configurable);
        d._open = true;
        d.editor.text = "Follow up";
        const route = findChild(d, "task-doc-draft-settings");
        verify(route.visible);
        route.clicked();
        compare(d.api.route, "jira|int-write-comments-jira");
        compare(d.api.drafts["work.pay"], "Follow up");
        d.account = {active:false, id:"second"};
        route.clicked();
        compare(d.api.route, "jira|int-connection-jira");
        d.askToSend();
        verify(!d.confirming && d.api.published.length === 0);
        d.providerId = "legacy";
        verify(d.editor.readOnly && !route.visible);
        findChild(d, "task-doc-draft-copy").clicked();
        compare(d.api.copied, "Follow up");
        d.taskId = "other";
        verify(!findChild(d, "task-doc-draft-start").visible);
        verify(!d.editor.visible);
        d.taskId = "pay";
        compare(d.editor.text, "Follow up");
    }

    function test_draft_actions_follow_local_text_across_ticket_and_permission_changes() {
        const d = makeFixture("TaskCommentDraft");
        verify(!findChild(d, "task-doc-draft-send"));
        verify(!findChild(d, "task-doc-draft-confirm"));
        d.continueDraft();
        tryCompare(d.editor, "activeFocus", true);
        d.editor.text = "Pending edit";
        verify(findChild(d, "task-doc-draft-clear").visible);
        d.taskId = "other";
        compare(d.api.drafts["work.pay"], "Pending edit");
        verify(!d.editor.activeFocus);
        tryVerify(() => !findChild(d, "task-doc-draft-send"));
        compare(d.editor.text, "");
        d.taskId = "pay";
        compare(d.editor.text, "Pending edit");
        d.api.allowed = true;
        ++d.api.mrRevision;
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        d.api.allowed = false;
        ++d.api.mrRevision;
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-draft-confirm"));
        compare(d.editor.text, "Pending edit");
        verify(findChild(d, "task-doc-comment-access").visible);
        d.publish();
        compare(d.api.published.length, 0);
        d.api.allowed = true;
        ++d.api.mrRevision;
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        d.taskId = "";
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-comment-access"));
        verify(!d.editor.activeFocus);
        compare(d.api.drafts["work.pay"], "Pending edit");
        compare(d.api.published.length, 0);
        d.taskId = "pay";
        d.continueDraft();
        findChild(d, "task-doc-draft-clear").clicked();
        tryVerify(() => !findChild(d, "task-doc-draft-send"));
        compare(d.api.drafts["work.pay"], "");
        tryCompare(findChild(d, "task-doc-draft-start"), "activeFocus", true);
    }

    function test_publication_requires_a_second_action_and_retains_failed_drafts() {
        const d = makeFixture("TaskCommentDraft");
        const fake = d.api;
        verify(!findChild(d, "task-doc-draft-confirm"));
        fake.allowed = true;
        ++fake.mrRevision;
        d._open = true;
        d.editor.forceActiveFocus(Qt.TabFocusReason);
        d.editor.text = "Investigate the 504.\n".repeat(75) + "<last>";
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        const dialog = findChild(d, "task-doc-draft-confirm");
        tryCompare(dialog, "opened", true);
        verify(dialog.fact.endsWith("<last>"));
        verify(dialog.eyebrow.includes(fake.address) && dialog.eyebrow.includes(fake.account));
        const viewport = findChild(dialog, "small-dialog-scroll");
        tryVerify(() => viewport.contentHeight > viewport.height);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => viewport.contentY > 0);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-draft-confirm"));
        tryCompare(d.editor, "activeFocus", true);
        compare(fake.published.length, 0);
        d.editor.text = "Publish exactly this.";
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        d.publish();
        d.publish();
        compare(fake.published.length, 1);
        compare(fake.published[0].body, "Publish exactly this.");
        verify(d.sending && d.editor.readOnly);
        fake.ticketCommentPosted("pay", false, "VPN");
        verify(!d.sending && !d.editor.readOnly && d.lastError === "VPN");
        compare(d.editor.text, fake.published[0].body);
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-draft-confirm"));
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        d.publish();
        fake.clearTaskCommentDraft("pay");
        fake.ticketCommentPosted("pay", true, "");
        compare(d.editor.text, "");
        verify(!d.sending && !d.editor.visible && !d.lastError);
    }

    function test_profile_changes_and_replaced_addresses_invalidate_preview() {
        const d = makeFixture("TaskCommentDraft");
        const fake = d.api;
        verify(!findChild(d, "task-doc-draft-confirm"));
        fake.allowed = true;
        ++fake.mrRevision;
        d._open = true;
        d.editor.text = "Work draft";
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        fake.address = "https://jira.example.test/browse/PAY-212";
        d.publish();
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-draft-confirm"));
        compare(fake.published.length, 0);
        verify(!!d.lastError);
        fake.address = "https://jira.example.test/browse/PAY-211";
        d.askToSend();
        tryVerify(() => d.confirming && d._confirmation.opened);
        fake.activeProfileId = "home";
        fake.activeProfileChanged();
        tryVerify(() => !d._confirmation && !findChild(d, "task-doc-draft-confirm"));
        compare(d.editor.text, "");
        compare(fake.drafts["work.pay"], "Work draft");
        compare(fake.published.length, 0);
    }
}
