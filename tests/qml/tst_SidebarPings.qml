// "Кому написать" in the sidebar (APP-321): the open asks beside every view,
// "Написал" moves a person to "жду ответа" (dogfood 2026-10-20) where
// "Ответил" takes them off and "Снова" brings them back, each by key too;
// Undo brings them back, the fold is kept, and "Люди" shows the true state.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SidebarPings"
    when: windowShown
    visible: true
    width: 320
    height: 600

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""
    property var made: []

    function init() {
        tc.savedSettings = AppController.appSettingsJson;
        tc.made = [];
        // The block is folded by default (dogfood 2026-10-23 #11); these
        // tests read its rows, so open it.
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.sidebarPingsOpen = true;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    function cleanup() {
        for (const id of tc.made) AppController.deletePerson(id);
        AppController.appSettingsJson = tc.savedSettings;
    }

    function person(name, question) {
        const d = AppController.newPersonDraft();
        d.name = name;
        d.id = AppController.suggestPersonId(name);
        d.question = question;
        d.state = "todo";
        verify(AppController.savePerson(d));
        tc.made.push(d.id);
        return d.id;
    }
    function make() {
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 260 }', host);
        verify(b !== null);
        return b;
    }

    function row(b, id) { return findChild(b, "sidebar-ping-" + id); }

    function test_find_copy_and_keyboard_menu_distinguish_same_name_and_role() {
        const ids = ["pingprobe.api", "pingprobe.web"];
        for (const id of ids) {
            const draft = AppController.newPersonDraft();
            draft.id = id;
            draft.name = "Pingprobe Anna";
            draft.role = "Backend";
            draft.question = "Check <retry> & logs";
            draft.state = "todo";
            verify(AppController.savePerson(draft));
            tc.made.push(id);
        }
        const panel = make();
        const first = findChild(row(panel, ids[0]), "sidebar-ping-open");
        first.forceActiveFocus();
        keyClick(Qt.Key_C, Qt.ControlModifier);
        compare(AppController.clipboardPlainText(), "@" + ids[0]);
        verify(!findChild(panel, "person-menu"), "Ctrl+C should not build the menu");
        const people = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        const find = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "addRequested" }', host);
        find.target = people;
        people.showFor(ids[1]);
        tryVerify(() => people.opened);
        const list = findChild(people, "people-dialog-list");
        tryVerify(() => !!list.currentItem && list.activeFocus);
        const handle = findChild(list.currentItem, "people-dialog-handle");
        verify(handle.visible);
        compare(handle.text, "@" + ids[1]);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        compare(find.count, 1, "use the existing contact picker");
        keyClick(Qt.Key_C, Qt.ControlModifier);
        compare(AppController.clipboardPlainText(), "@" + ids[1]);
        verify(!findChild(people, "person-menu"), "showing a contact and copying its handle are independent of the menu");
        const question = findChild(people, "people-dialog-question");
        question.selectAll();
        compare(question.selectedText, "Check <retry> & logs");
        list.forceActiveFocus();
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        const menu = findChild(people, "person-menu");
        tryVerify(() => menu.visible);
        AppController.copyToClipboard("sentinel");
        findChild(menu, "person-menu-copy").triggered();
        compare(AppController.clipboardPlainText(), "@" + ids[1]);
        menu.close();
        people.close();
    }

    function test_copy_does_not_cross_profiles_with_identical_people() {
        const original = AppController.activeProfileId;
        const id = person("Pingprobe Same", "Original question");
        const old = AppController.personById(id);
        const menu = createTemporaryQmlObject('import TodoCpp; PersonMenu { }', host);
        const other = AppController.createProfile("Pingprobe second profile");
        verify(other && other !== original);
        try {
            AppController.activeProfileId = other;
            const draft = AppController.newPersonDraft();
            draft.id = id;
            draft.name = old.name;
            draft.question = old.question;
            draft.state = old.state;
            verify(AppController.savePerson(draft));
            AppController.copyToClipboard("sentinel");
            menu.copyContact(old);
            compare(AppController.clipboardPlainText(), "sentinel");
            menu.openFor(old);
            compare(menu.popup, null, "an old row must not open another profile's contact");
            menu.openFor(AppController.personById(id));
            const popup = menu.popup;
            tryCompare(popup, "opened", true);
            AppController.activeProfileId = original;
            tryCompare(popup, "visible", false);
            verify(!popup.person.id);
        } finally {
            AppController.activeProfileId = original;
            AppController.deleteProfile(other);
        }
    }

    function test_popover_ignores_the_fold_and_only_builds_rows_while_visible() {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.sidebarPingsOpen = false;
        AppController.appSettingsJson = JSON.stringify(s);
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 310; inPopover: true; visible: false }', host);
        const before = b.todoCount;
        const id = person("Pingprobe Hidden", "the deploy");
        compare(b.todoCount, before + 1);
        verify(row(b, id) === null);
        b.visible = true;
        tryVerify(() => row(b, id) !== null, 1000);
        verify(b.open);
        verify(!findChild(b, "sidebar-pings-head").visible);
        b.visible = false;
        tryVerify(() => row(b, id) === null, 1000);
        AppController.setPersonState(id, "pinged");
        compare(b.todoCount, before);
        b.visible = true;
        tryVerify(() => row(b, id) !== null && row(b, id).waiting, 1000);
        compare(JSON.parse(AppController.appSettingsJson).sidebarPingsOpen, false);
    }

    function test_popover_empty_still_offers_add_person() {
        const previous = AppController.activeProfileId;
        const fresh = AppController.createProfile("Pingprobe empty " + Date.now());
        verify(fresh.length > 0);
        try {
            const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 310; inPopover: true }', host);
            verify(!b.hasAny);
            verify(findChild(b, "sidebar-pings-empty").visible);
            const added = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "personAddRequested" }', host);
            added.target = b;
            const add = findChild(b, "sidebar-pings-add");
            tryVerify(() => add.visible && add.width > 0 && add.height > 0);
            mouseClick(add);
            compare(added.count, 1);
            const people = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
            const pick = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "addRequested" }', host);
            pick.target = people;
            people.showFor("");
            tryVerify(() => people.opened && findChild(people, "people-dialog-add").activeFocus);
            keyClick(Qt.Key_Return);
            compare(pick.count, 1);
            people.close();
        } finally {
            AppController.activeProfileId = previous;
            AppController.deleteProfile(fresh);
        }
    }

    function test_narrow_dialog_keeps_contact_actions_below_the_list() {
        const id = person("Pingprobe small window", "Check the retry");
        const people = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        people.showFor(id);
        people.width = Math.min(people.width, Theme.px(408));
        tryVerify(() => people.opened);
        const list = findChild(people, "people-dialog-list");
        const copy = findChild(people, "people-dialog-copy");
        const area = people.contentItem;
        tryVerify(() => list.height > 0 && copy.mapToItem(area, 0, 0).y >= list.mapToItem(area, 0, list.height).y);
        for (const name of ["add", "copy", "wrote", "defer", "dismiss"]) {
            const item = findChild(people, "people-dialog-" + name);
            verify(item.visible && item.width > 0, name);
            verify(item.mapToItem(area, 0, 0).x >= -1, name);
            verify(item.mapToItem(area, item.width, 0).x <= area.width + 1, name);
        }
        people.close();
    }

    function test_compact_people_widget_keeps_all_actions_inside() {
        const id = person("Pingprobe Anna", "Check the retry");
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 130; inPopover: true }', host);
        const r = row(b, id);
        verify(!!r);
        const name = findChild(r, "sidebar-ping-name");
        const state = findChild(r, "sidebar-ping-sub");
        const move = findChild(r, "sidebar-ping-action");
        const add = findChild(b, "sidebar-pings-add");
        tryVerify(() => state.height > 0 && move.mapToItem(b, 0, 0).y >= state.mapToItem(b, 0, state.height).y);
        for (const item of [name, state, move, add]) {
            verify(item.visible && item.width > 0, item.objectName);
            verify(item.mapToItem(b, item.width, 0).x <= b.width + 1, item.objectName);
        }
        mouseClick(move);
        tryVerify(() => AppController.personById(id).state === "pinged");
    }

    function test_popover_button_moves_person_without_opening_the_card() {
        const id = person("Pingprobe Toggle", "the release");
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 310; inPopover: true }', host);
        const opened = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "personRequested" }', host);
        opened.target = b;
        const button = () => row(b, id) && findChild(row(b, id), "sidebar-ping-action");
        tryVerify(() => !!button() && button().visible && button().width > 0);
        compare(button().text, I18n.t("today.wrote"));
        mouseClick(button());
        tryVerify(() => !!button() && row(b, id).waiting && button().width > 0);
        compare(button().text.toLowerCase(), I18n.t("waits.gone.back").toLowerCase());
        mouseClick(button());
        compare(AppController.personById(id).state, "todo");
        compare(opened.count, 0);
        // The Repeater has replaced the row. Wait for the new hit target to
        // have its width as well as a height before clicking its avatar.
        const avatar = () => row(b, id) && findChild(row(b, id), "sidebar-ping-open");
        tryVerify(() => !!avatar() && avatar().width >= 40 && avatar().height >= 20);
        mouseClick(avatar(), 20, 10);
        compare(opened.count, 1);
        compare(opened.signalArguments[0][0], id);
    }

    function test_wrote_keeps_them_as_a_wait_and_replied_goes_last() {
        const id = person("Pingprobe Viktor", "about the release");
        const b = make();
        tryVerify(() => row(b, id) !== null, 1000, "the ask is not in the sidebar");
        verify(b.visible);
        verify(!row(b, id).waiting);
        const asks = b.todoCount;
        AppController.setPersonState(id, "pinged");
        tryVerify(() => row(b, id) !== null && row(b, id).waiting, 1000, "wrote took them off instead of waiting");
        const sub = findChild(row(b, id), "sidebar-ping-sub");
        // "жду ответа · about the release", the age on the name's line
        // (dogfood 2026-10-22).
        compare(sub.text, I18n.t("pings.st.pinged") + " · about the release");
        verify(findChild(row(b, id), "sidebar-ping-age").text.length > 0, "how long it has been a wait");
        compare(findChild(row(b, id), "sidebar-ping-initials").text, "PV", "two initials");
        compare(row(b, id).opacity, 1, "a wait is not dimmed, an answer is");
        compare(b.todoCount, asks - 1, "a wait is not counted as an ask");
        // The asks, then the waits, then the answers.
        const order = { todo: 0, pinged: 1, replied: 2 };
        const items = b.items;
        for (let i = 1; i < items.length; i++)
            verify(order[items[i - 1].state] <= order[items[i].state], "out of order at " + i);
        AppController.undo();
        tryVerify(() => row(b, id) !== null && !row(b, id).waiting, 1000, "undo did not bring the ask back");
        AppController.setPersonState(id, "pinged");
        AppController.setPersonState(id, "replied");
        tryVerify(() => row(b, id) !== null && row(b, id).replied, 1000, "replied is not shown as answered");
        tryVerify(() => row(b, id).opacity < 1, 1000, "an answer is not dimmed");
        compare(findChild(row(b, id), "sidebar-ping-sub").text, I18n.t("pings.st.replied") + " · about the release");
        compare(b.items[b.items.length - 1].state, "replied", "answers go last");
        compare(AppController.personById(id).state, "replied");
    }

    function test_every_move_has_a_key_on_the_focused_row() {
        const id = person("Pingprobe Keys", "");
        const b = make();
        tryVerify(() => row(b, id) !== null, 1000);
        findChild(row(b, id), "sidebar-ping-open").forceActiveFocus();
        verify(findChild(row(b, id), "sidebar-ping-keys").visible, "the keys are shown on the focused row");
        const opened = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "personRequested" }', host);
        opened.target = b;
        keyClick(Qt.Key_Return);
        compare(AppController.personById(id).state, "pinged", "Return = wrote");
        compare(opened.count, 0, "Return does not also open the person");
        tryVerify(() => row(b, id) !== null && findChild(row(b, id), "sidebar-ping-open").activeFocus, 1000,
                  "the cursor stays on the person");
        compare(findChild(row(b, id), "sidebar-ping-keys").text, I18n.t("pings.keys.waiting") + " · " + I18n.t("pings.keys.done"));
        keyClick(Qt.Key_Backspace);
        compare(AppController.personById(id).state, "todo", "Backspace = write again");
        tryVerify(() => row(b, id) !== null && findChild(row(b, id), "sidebar-ping-open").activeFocus, 1000);
        keyClick(Qt.Key_Return);
        tryVerify(() => row(b, id) !== null && findChild(row(b, id), "sidebar-ping-open").activeFocus, 1000);
        keyClick(Qt.Key_Return);
        compare(AppController.personById(id).state, "replied", "Return on a wait = replied");
    }

    function test_focused_shortcuts_fit_below_the_contact_action() {
        const id = person("Pingprobe Followup", "Check the release");
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 260; inPopover: true }', host);
        tryVerify(() => !!row(b, id));
        findChild(row(b, id), "sidebar-ping-open").forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryVerify(() => row(b, id) && row(b, id).waiting && findChild(row(b, id), "sidebar-ping-open").activeFocus);
        const tip = findChild(row(b, id), "sidebar-ping-keys");
        const action = findChild(row(b, id), "sidebar-ping-action");
        for (const w of [260, 172]) {
            b.width = w;
            tryVerify(() => tip.visible && !tip.truncated && tip.width > w * 0.75 && tip.width <= w);
            verify(tip.text.includes(I18n.t("pings.keys.done")));
            tryVerify(() => tip.mapToItem(action, 0, 0).y >= action.height - 1);
            tryVerify(() => tip.mapToItem(row(b, id), 0, tip.height).y <= row(b, id).height + 1);
        }
    }

    function test_a_time_to_write_shows_on_the_row() {
        const id = person("Pingprobe Time", "");
        const d = AppController.personById(id);
        const w = AppController.parsePingWhen("завтра 15:00");
        verify(w.ok);
        d.remindAt = w.at;
        d.remindHasTime = w.hasTime;
        verify(AppController.savePerson(d));
        const b = make();
        tryVerify(() => row(b, id) !== null, 1000);
        compare(findChild(row(b, id), "sidebar-ping-sub").text, I18n.t("pings.st.todo") + " · " + w.label);
        // Written: the time is spent.
        AppController.setPersonState(id, "pinged");
        verify(!AppController.personById(id).remindAt);
    }

    // The person dialog opens on the person asked for and says the true
    // state: a wait, never "replied".
    function test_reply_requires_a_verified_route_and_never_uses_the_local_question() {
        const id = person("Pingprobe Chat", "private local question");
        const dialog = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        const offline = {id: "local", personId: id, peer: "u", owner: "me", login: "test",
                         host: "https://example.invalid", type: "D", channel: "d", reason: "offline"};
        dialog.showFor(offline, "first");
        tryVerify(() => dialog.opened);
        const composer = findChild(dialog, "mattermost-composer");
        const permission = findChild(dialog, "mattermost-permission");
        const send = findChild(dialog, "mattermost-send");
        compare(dialog.replyCode, "offline");
        compare(composer.text, "");
        verify(!permission.visible);
        dialog.action = "read";
        dialog.received("local", {code: "read", account: "me", posts: []});
        composer.text = "draft to first thread";
        verify(!send.enabled);
        permission.checked = true;
        verify(send.enabled);
        send.clicked();
        verify(dialog.confirm);
        compare(dialog.action, "");
        dialog.reviewedAt = Date.now() + 100;
        send.clicked();
        verify(dialog.confirm, "a double click must not send");
        compare(dialog.action, "");
        composer.text += "!";
        verify(!dialog.confirm, "changing a draft invalidates its confirmation");
        verify(!permission.checked, "permission applies to a single message");
        permission.checked = true;
        dialog.action = "send";
        dialog.received("local", {code: "uncertain"});
        verify(!dialog.ready && !permission.checked);
        compare(composer.text, "draft to first thread!");
        dialog.action = "read";
        dialog.received("local", {code: "read", account: "me", posts: []});
        verify(dialog.ready && !send.enabled);
        compare(composer.text, "draft to first thread!");
        dialog.saveDraft();
        dialog.chooseThread("second");
        compare(composer.text, "");
        verify(!permission.checked);
        dialog.chooseThread("first");
        compare(composer.text, "draft to first thread!");
        compare(AppController.personById(id).question, "private local question");
        compare(AppController.personById(id).state, "todo");
        dialog.close();
    }

    function test_conversation_confirms_locally_and_keeps_each_draft_at_its_address() {
        const id = person("Pingprobe Draft", "This question is private");
        const route = {id: "local", personId: id, peer: "u", owner: "me", login: "test",
            host: "https://example.invalid", type: "D", channel: "d", reason: "offline"};
        const dialog = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        const composer = findChild(dialog, "mattermost-composer");
        const permission = findChild(dialog, "mattermost-permission");
        const load = () => {
            dialog.action = "read";
            dialog.received("local", {code: "read", account: "me", posts: []});
        };
        dialog.showFor(route, "first");
        tryCompare(dialog, "opened", true);
        load();
        composer.text = "First draft";
        composer.cursorPosition = 3;
        permission.checked = true;
        dialog.stage();
        verify(dialog.confirm);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !dialog.confirm);
        verify(dialog.visible && !permission.checked);
        verify(composer.activeFocus);
        compare(composer.text, "First draft");
        compare(composer.cursorPosition, 3, "canceling confirmation preserves the cursor");
        dialog.action = "send";
        dialog.dismissTop();
        verify(dialog.visible, "an in-flight write cannot be dismissed");
        dialog.received("local", {code: "uncertain"});
        const key = dialog.draftKey;
        compare(composer.cursorPosition, 3, "an uncertain reply preserves the cursor");
        dialog.dismissTop();
        tryCompare(dialog, "visible", false);
        compare(dialog.drafts[key].position, 3, "saved while closing");
        for (const other of [{host: "https://elsewhere.invalid"}, {channel: "another"}, {owner: "other"}, {peer: "third"}]) {
            dialog.showFor(Object.assign({}, route, other), "first");
            tryCompare(dialog, "opened", true);
            load();
            compare(composer.text, "");
            verify(!permission.checked && !dialog.confirm);
        }
        dialog.showFor(route, "first");
        load();
        compare(composer.text, "First draft");
        compare(composer.cursorPosition, 3);
        verify(dialog.uncertain && !permission.checked && !dialog.confirm);
        compare(findChild(dialog, "mattermost-status").text, I18n.t("chat.uncertain"));
        compare(AppController.personById(id).question, "This question is private");
        dialog.close();
    }

    function test_new_chat_focus_and_draft_survive_a_profile_round_trip() {
        const home = AppController.activeProfileId;
        const id = person("Pingprobe Chat Profiles", "private");
        const route = {id: "local", personId: id, peer: "u", owner: "me", login: "test",
                       host: "https://example.invalid", type: "D", channel: "d", reason: "offline"};
        const chat = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        const composer = findChild(chat, "mattermost-composer");
        const permission = findChild(chat, "mattermost-permission");
        const open = () => {
            chat.showFor(route, "");
            tryVerify(() => chat.opened);
            chat.action = "read";
            chat.received("local", {code: "read", account: "me", posts: []});
            tryVerify(() => composer.activeFocus);
            verify(!permission.checked && !chat.confirm);
        };
        open();
        composer.text = "Private in home";
        composer.cursorPosition = 3;
        permission.checked = true;
        const other = AppController.createProfile("Pingprobe Chat Other");
        verify(other && other !== home);
        try {
            AppController.activeProfileId = other;
            tryCompare(chat, "visible", false);
            const draft = AppController.newPersonDraft();
            draft.id = id;
            draft.name = "Pingprobe Chat Profiles";
            verify(AppController.savePerson(draft));
            open();
            compare(composer.text, "");
            composer.text = "Only in second profile";
            AppController.activeProfileId = home;
            tryCompare(chat, "visible", false);
            open();
            compare(composer.text, "Private in home");
            compare(composer.cursorPosition, 3);
        } finally {
            chat.close();
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_keyboard_thread_round_trip_and_separate_question_drafts() {
        const first = person("Pingprobe Build", "When will CI finish?");
        const other = person("Pingprobe Review", "Review?");
        const dialog = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        // Supply in-memory reads, even when crossing a thread. No account or transport.
        const route = {id: "local", personId: first, peer: "u", owner: "me", login: "test",
                       host: "https://example.invalid", type: "D", channel: "d", reason: "offline"};
        const posts = ["a", "b", "c"].map(id => ({id, root: id, date: new Date(), message: id, author: "test", attachments: 0}));
        const receive = data => {
            dialog.action = "read";
            dialog.received("local", {code: "read", account: "me", posts: data});
        };
        dialog.showFor(route, "");
        tryVerify(() => dialog.opened);
        const list = findChild(dialog, "mattermost-posts");
        const composer = findChild(dialog, "mattermost-composer");
        receive(posts);
        tryCompare(list, "currentIndex", 2);
        composer.text = "just the build";
        list.forceActiveFocus();
        tryVerify(() => list.activeFocus);
        keyClick(Qt.Key_Up);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Return);
        compare(dialog.thread, "b");
        receive([posts[1]]);
        compare(composer.text, "");
        composer.text = "a separate thread";
        keyClick(Qt.Key_Left, Qt.AltModifier);
        compare(dialog.thread, "");
        receive(posts);
        tryCompare(list, "currentIndex", 1);
        compare(composer.text, "just the build");
        dialog.showFor(Object.assign({}, route, {personId: other}), "");
        compare(composer.text, "");
        dialog.showFor(route, "b");
        compare(composer.text, "a separate thread");
        verify(!findChild(dialog, "mattermost-permission").checked);
        dialog.close();
    }

    function test_chat_search_reaches_a_long_message_without_searching_or_changing_the_draft() {
        const id = person("Pingprobe Search", "Private local question");
        const chat = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        const route = {id: "local", personId: id, peer: "peer", owner: "owner", login: "anna",
                       host: "https://example.invalid", type: "D", channel: "local", reason: "offline"};
        const log = Array.from({length: 450}, (_, n) => n === 333 ? "MATCH-333" : "line " + n).join("\n");
        const posts = ["first", log, "last"].map((message, index) => ({
            id: "local-" + index, root: "local-" + index, date: new Date(), message, author: "Anna", attachments: 0
        }));
        const receive = data => {
            chat.action = "read";
            chat.received("local", {code: "read", account: "me", posts: data});
        };
        chat.showFor(route, "");
        tryVerify(() => chat.opened);
        receive(posts);
        const list = findChild(chat, "mattermost-posts");
        const composer = findChild(chat, "mattermost-composer");
        composer.text = "Private draft MATCH-333";
        composer.cursorPosition = 3;
        composer.forceActiveFocus();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const finder = findChild(chat, "mattermost-find-bar");
        tryVerify(() => finder.visible);
        const field = findChild(finder, "note-find-field");
        compare(field.text, "");
        field.text = "MATCH-333";
        tryVerify(() => finder.totalMatches === 1 && !!chat.markedPost);
        compare(chat.markedPost.selectedText, "MATCH-333");
        compare(list.currentIndex, 1);
        tryVerify(() => {
            const body = chat.markedPost;
            const rect = body.positionToRectangle(body.selectionStart);
            const y = body.mapToItem(list, 0, rect.y).y;
            return y >= -1 && y + rect.height <= list.height + 1;
        });
        keyClick(Qt.Key_Escape);
        tryVerify(() => !finder.visible && composer.activeFocus);
        compare(composer.cursorPosition, 3);
        compare(composer.text, "Private draft MATCH-333");
        list.forceActiveFocus();
        keyClick(Qt.Key_C, Qt.ControlModifier);
        compare(AppController.clipboardPlainText().replace(/\r/g, ""), log);
        keyClick(Qt.Key_Return);
        compare(chat.thread, posts[1].id);
        receive([posts[1]]);
        composer.text = "Reply draft";
        composer.cursorPosition = 4;
        const permission = findChild(chat, "mattermost-permission");
        permission.checked = true;
        chat.stage();
        verify(chat.confirm);
        keyClick(Qt.Key_Escape);
        verify(chat.visible && !chat.confirm && !permission.checked);
        compare(chat.thread, posts[1].id);
        keyClick(Qt.Key_Escape);
        verify(chat.visible);
        compare(chat.thread, "");
        receive(posts);
        tryCompare(list, "currentIndex", 1);
        compare(composer.text, "Private draft MATCH-333");
        chat.openThread(posts[1]);
        compare(composer.text, "Reply draft");
        compare(composer.cursorPosition, 4);
        chat.close();
    }

    function test_return_to_an_older_chat_message_keeps_its_place_only_in_the_same_channel() {
        const id = person("Paginated conversation", "");
        const chat = createTemporaryQmlObject('import TodoCpp; MattermostConversation { }', host);
        const route = { id: "local", personId: id, peer: "peer", owner: "owner", login: "anna",
            host: "https://example.invalid", type: "D", channel: "local", reason: "offline" };
        const posts = Array.from({length: 70}, (_, n) => ({
            id: "post-" + n, root: "post-" + n, date: new Date(), author: "Anna", attachments: 0,
            message: n === 5 ? Array.from({length: 160}, (_, i) => "line " + i).join("\n") : "message " + n
        }));
        const receive = (data, action = "read", before = "more", account = "me") => {
            chat.action = action;
            chat.received("local", {code: "read", account, posts: data, before});
        };
        chat.showFor(route, "");
        tryVerify(() => chat.opened);
        const list = findChild(chat, "mattermost-posts");
        const composer = findChild(chat, "mattermost-composer");
        receive(posts.slice(30, 60));
        receive(posts.slice(0, 30), "older", "older-page");
        tryCompare(list, "count", 60);
        list.forceActiveFocus();
        list.currentIndex = 5;
        list.positionViewAtIndex(5, ListView.Beginning);
        waitForRendering(list);
        list.contentY += 900;
        const offset = list.itemAtIndex(5).y - list.contentY;
        verify(offset < -500);
        composer.text = "draft in channel";
        keyClick(Qt.Key_Return);
        compare(chat.thread, posts[5].id);
        receive([posts[5]]);
        composer.text = "draft in thread";
        keyClick(Qt.Key_Escape);
        compare(chat.thread, "");
        receive(posts.slice(37, 67));
        tryCompare(list, "count", 67);
        tryCompare(list, "currentIndex", 5);
        tryVerify(() => !!list.itemAtIndex(5) && Math.abs(list.itemAtIndex(5).y - list.contentY - offset) < 2);
        compare(composer.text, "draft in channel");
        compare(chat.before, "older-page");
        keyClick(Qt.Key_Return);
        receive([posts[5]]);
        compare(composer.text, "draft in thread");
        keyClick(Qt.Key_Escape);
        receive(posts.slice(37, 67));
        list.currentIndex = 54;
        keyClick(Qt.Key_Return);
        compare(chat.thread, posts[54].id);
        receive([posts[54]]);
        keyClick(Qt.Key_Escape);
        // A message removed while we were in the thread is absent from
        // the refreshed page. Keep the older pages and land on the newest.
        receive(posts.slice(38, 68).filter(post => post.id !== posts[54].id));
        tryCompare(list, "count", 67);
        compare(chat.posts[list.currentIndex].id, posts[67].id);
        verify(!chat.posts.some(post => post.id === posts[54].id));
        keyClick(Qt.Key_Return);
        receive([posts[67]]);
        keyClick(Qt.Key_Escape);
        receive(posts.slice(38, 68), "read", "new-page", "another-account");
        tryCompare(list, "count", 30);
        compare(chat.posts[0].id, posts[38].id);
        compare(chat.before, "new-page");
        chat.close();
    }

    function test_picker_refresh_rejects_a_deleted_recipient() {
        const id = person("Pingprobe Lookup", "Review in progress");
        const picker = createTemporaryQmlObject('import TodoCpp; PersonPicker { pickOnly: true }', host);
        const picked = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "personPicked" }', host);
        picked.target = picker;
        picker.open_();
        tryCompare(picker, "opened", true);
        const field = findChild(picker, "person-picker-search");
        field.text = "@" + id;
        tryVerify(() => picker.matches.length && picker.matches[0].personId === id);
        AppController.deletePerson(id);
        picker._accept();
        compare(picked.count, 0);
        verify(picker.visible);
        compare(field.text, "@" + id);
        verify(!AppController.personById(id).id);
        picker.close();
    }

    function test_open_an_imported_channel_contact_without_creating_a_question() {
        const previous = AppController.docsState;
        const activeId = person("Pingprobe Existing", "Do not replace");
        const picker = createTemporaryQmlObject('import TodoCpp; PersonPicker { }', host);
        const dlg = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        try {
            AppController.docsState = JSON.stringify({contacts: [{
                name: "Zeta Unique", source: "mattermost", mmId: "peer", mattermost: "@zeta.unique",
                mm: {mattermost: "@zeta.unique"}, mmHost: "https://example.invalid", mmOwner: "owner",
                mmChannels: [{name: "support", channel: "channel", type: "O", team: "team"}]
            }]});
            const before = AppController.openPings().length;
            picker.personPicked.connect(id => { tc.made.push(id); dlg.showFor(id); });
            picker.open_();
            tryVerify(() => picker.opened);
            const field = findChild(picker, "person-picker-search");
            field.text = "zeta.unique";
            field.forceActiveFocus();
            tryVerify(() => field.activeFocus && picker.matches.length === 1);
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            tryVerify(() => dlg.opened && dlg.current.name === "Zeta Unique");
            compare(dlg.current.state, "idle");
            compare(AppController.openPings().length, before);
            compare(dlg.conversations.length, 2);
            verify(dlg.conversations.every(t => !!t.reason), "offline contacts must never start a request");
            compare(dlg.visibleConversations.length, 1, "one offline notice per account");
            compare(findChild(dlg, "people-dialog-list").currentIndex, -1);
            compare(AppController.personById(activeId).question, "Do not replace");
            const settings = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "trackerSettingsRequested" }', host);
            settings.target = AppController;
            const button = findChild(dlg, "people-chat-settings");
            verify(button.visible);
            button.clicked();
            compare(settings.count, 1);
            compare(settings.signalArguments[0][0], "mattermost");
            compare(settings.signalArguments[0][1], "int-connection-mattermost");
            tryVerify(() => !dlg.visible);
        } finally {
            picker.close();
            dlg.close();
            AppController.docsState = previous;
        }
    }

    function test_answer_just_the_selected_question() {
        const id = person("Pingprobe Reviewer", "");
        AppController.setPersonState(id, "pinged");
        const tasks = [];
        const dlg = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        try {
            for (const title of ["schema", "deadline"]) {
                const d = AppController.newTaskDraft("todo");
                d.title = title;
                verify(AppController.saveTask(d));
                tasks.push(d.id);
                AppController.setWaitingOn(d.id, id);
            }
            dlg.showFor(id);
            tryVerify(() => dlg.opened && dlg.linkedTasks.length === 2);
            verify(!findChild(dlg, "people-dialog-replied").visible);
            const chosen = findChild(dlg.contentItem, "people-answer-" + tasks[0]);
            verify(!!chosen);
            chosen.clicked();
            tryCompare(dlg, "currentId", id);
            compare(dlg.linkedTasks.length, 1);
            compare(dlg.linkedTasks[0].id, tasks[1]);
            compare(dlg.history[0].taskId, tasks[0]);
            AppController.undo();
            compare(dlg.linkedTasks.length, 2);
            compare(dlg.history.length, 0);
        } finally {
            dlg.close();
            for (const taskId of tasks) AppController.deleteTask(taskId);
        }
    }

    function test_people_reopen_by_identity_and_remove_only_the_reminder() {
        const one = person("Pingprobe Mirror", "First");
        const two = person("Pingprobe Mirror", "Second");
        verify(one !== two);
        verify(AppController.setReplyOwed(two, AppController.activeProfileId, true));
        const dlg = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        dlg.showFor(two);
        tryCompare(dlg, "opened", true);
        compare(findChild(dlg, "people-dialog-wrote").text, I18n.t("people.answered"));
        compare(dlg.current.question, "Second");
        dlg.close();
        tryCompare(dlg, "visible", false);
        dlg.showFor("");
        tryCompare(dlg, "opened", true);
        compare(dlg.currentId, two);
        findChild(dlg, "people-dialog-list").forceActiveFocus();
        keyClick(Qt.Key_Delete);
        compare(AppController.personById(one).state, "todo");
        compare(AppController.personById(two).state, "idle");
        compare(AppController.personById(two).question, "Second");
        AppController.undo();
        tryVerify(() => AppController.personById(two).replyOwed);
        dlg.close();
    }

    function test_person_menu_confirms_the_exact_contact_and_detects_a_changed_question() {
        const id = person("Pingprobe Name", "Old question");
        const actions = createTemporaryQmlObject('import TodoCpp; PersonMenu { }', host);
        actions.openFor({ id });
        const menu = actions.popup;
        tryCompare(menu, "opened", true);
        const item = findChild(menu, "person-menu-delete");
        item.triggered();
        menu.close();
        const prompt = menu.confirmation;
        tryCompare(prompt, "opened", true);
        verify(prompt.fact.includes(id) && prompt.fact.includes("Old question"));
        keyClick(Qt.Key_Escape);
        tryCompare(prompt, "visible", false);
        verify(!!AppController.personById(id).id);
        actions.openFor({ id });
        compare(actions.popup, menu);
        tryCompare(menu, "opened", true);
        const draft = AppController.personById(id);
        draft.question = "More recent";
        verify(AppController.savePerson(draft));
        item.triggered();
        verify(!prompt.visible);
        compare(AppController.personById(id).question, "More recent");
        menu.close();
    }

    function test_people_dialog_shows_the_person_and_the_wait() {
        const first = person("Pingprobe Aaa", "");
        const id = person("Pingprobe Zed", "");
        AppController.setPersonState(first, "pinged");
        AppController.setPersonState(first, "replied");
        AppController.setPersonState(id, "pinged");
        const dlg = createTemporaryQmlObject('import TodoCpp; PeopleDialog { }', host);
        dlg.showFor(id);
        tryVerify(() => dlg.opened, 1000);
        wait(50);
        compare(dlg.currentId, id, "another person took over the detail");
        const st = findChild(dlg, "people-dialog-state");
        verify(st.text.indexOf(I18n.t("pings.waitingCap")) === 0, st.text);
        verify(findChild(dlg, "people-dialog-replied").visible);
        verify(!findChild(dlg, "people-dialog-wrote").visible);
        verify(findChild(dlg, "people-dialog-todo").visible);
        // Ctrl+Return in the list closes the wait, Backspace puts it back.
        findChild(dlg, "people-dialog-list").forceActiveFocus();
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        compare(AppController.personById(id).state, "replied");
        keyClick(Qt.Key_Backspace);
        compare(AppController.personById(id).state, "todo");
        dlg.close();
    }

    // A CODEOWNERS row opens the PR from the forge's answer: https only.
    function test_only_a_web_link_is_opened() {
        const b = make();
        verify(b.isWebUrl("https://github.com/team/app/pull/12"));
        verify(b.isWebUrl("HTTPS://code.corp/team/app/-/merge_requests/5"));
        verify(!b.isWebUrl("http://github.com/team/app/pull/12"));
        verify(!b.isWebUrl("file:///C:/Windows/System32/calc.exe"));
        verify(!b.isWebUrl("javascript:alert(1)"));
        verify(!b.isWebUrl("ms-settings:"));
        verify(!b.isWebUrl("https://"));
        verify(!b.isWebUrl(""));
        verify(!b.isWebUrl(undefined));
    }

    function test_folded_until_opened() {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        delete s.sidebarPingsOpen;
        AppController.appSettingsJson = JSON.stringify(s);
        person("Pingprobe Lena", "a deploy");
        const b = make();
        verify(!b.open, "Кому написать is open on a fresh profile");
        findChild(b, "sidebar-pings-fold").activated();
        verify(b.open);
        compare(JSON.parse(AppController.appSettingsJson).sidebarPingsOpen, true);
    }

    function test_the_fold_is_kept() {
        person("Pingprobe Olga", "a certificate");
        const b = make();
        verify(b.open);
        findChild(b, "sidebar-pings-fold").activated();
        verify(!b.open);
        compare(JSON.parse(AppController.appSettingsJson).sidebarPingsOpen, false);
        const again = make();
        verify(!again.open, "a new sidebar opened it again");
        findChild(again, "sidebar-pings-fold").activated();
        verify(again.open);
    }

    function test_back_to_the_list_from_people() {
        const id = person("Pingprobe Dima", "review");
        AppController.setPersonState(id, "pinged");
        compare(AppController.personById(id).state, "pinged");
        AppController.setPersonState(id, "todo");
        compare(AppController.personById(id).state, "todo");
        verify(AppController.openPings().some(p => p.id === id));
    }

    function test_reading_a_review_is_local_to_its_profile_and_project() {
        const home = AppController.activeProfileId;
        const url = "https://gitlab.example.test/core/payments/-/merge_requests/481";
        const second = url.replace("core/", "other/");
        const raw = JSON.stringify([{id: "d1", individual_note: false, notes: [
            {id: 44, type: "DiffNote", body: "Approved?", author: {username: "guest"},
             created_at: new Date(Date.now() - 1800000).toISOString(), system: false, resolvable: true, resolved: false}]}]);
        const seed = target => AppController.setMrThreadsForTest("gitlab", target, "Invoice", "me", ["guest"], "me", raw);
        AppController.clearMrThreadsForTest();
        let fresh = "";
        try {
            verify(seed(url));
            verify(seed(second));
            const rows = AppController.mrReviewPings();
            compare(rows.length, 2);
            const opened = rows.find(row => row.url === url);
            compare(opened.profileId, home);
            compare(opened.provider, "gitlab");
            compare(opened.project, "core/payments");
            compare(opened.state, "replied");
            AppController.markPingRead("r:" + opened.key, opened.at);
            compare(AppController.mrReviewPings().length, 1);
            const left = AppController.mrReviewPings()[0];
            compare(left.url, second);
            fresh = AppController.createProfile("Pingprobe mirror " + Date.now());
            verify(!!fresh);
            AppController.clearMrThreadsForTest();
            verify(seed(url));
            verify(seed(second));
            const other = AppController.mrReviewPings();
            compare(other.length, 2, "server and reviewer are the same in a different profile");
            verify(other.every(row => row.key !== opened.key && row.profileId === fresh));
            AppController.markPingRead("r:" + left.key, left.at);
            compare(AppController.mrReviewPings().length, 2);
            AppController.activeProfileId = home;
            AppController.clearMrThreadsForTest();
            verify(seed(second));
            compare(AppController.mrReviewPings().length, 1, "stale read request must also leave the original profile alone");
        } finally {
            AppController.activeProfileId = home;
            AppController.clearMrThreadsForTest();
            if (fresh) AppController.deleteProfile(fresh);
        }
    }

    // The reviewers of my own request, as the forge says (dogfood
    // 2026-10-22): asked and silent is a wait, a word since is an answer.
    function test_reviewers_of_my_request_wait_or_answered() {
        AppController.clearMrThreadsForTest();
        const url = "https://gitlab.company.ru/tel/app/-/merge_requests/2342";
        const raw = JSON.stringify([{ id: "d1", individual_note: false, notes: [
            { id: 301, type: "DiffNote", body: "nit", author: { username: "irareviewer" },
              created_at: new Date(Date.now() - 3600 * 1000).toISOString(), system: false, resolvable: true, resolved: false }] }]);
        verify(AppController.setMrThreadsForTest("gitlab", url, "Retry", "fin", ["irareviewer", "maxreviewer"], "fin", raw));
        const b = make();
        tryVerify(() => b.reviews.length === 2, 1000, "no reviewer rows");
        const max = b.items.find(it => it.kind === "review" && it.name === "maxreviewer");
        const ira = b.items.find(it => it.kind === "review" && it.name === "irareviewer");
        compare(max.state, "pinged", "asked and silent is a wait");
        compare(max.reason, I18n.t("pings.review").arg("!2342"));
        compare(ira.state, "replied", "a word since the ask is an answer");
        verify(b.items.indexOf(max) < b.items.indexOf(ira), "the answer goes below the wait");
        AppController.clearMrThreadsForTest();
        tryVerify(() => b.reviews.length === 0, 1000);
    }

    // Leaves by itself (dogfood 2026-10-22): an answer once opened from its
    // row; my own ask with Del or the menu's "Готово", Undo brings it back.
    function test_done_with_del_and_an_answer_read_leaves() {
        const ada = tc.person("Ada Qa", "");
        const bob = tc.person("Bob Qa", "");
        AppController.setPersonState(bob, "replied");
        const b = make();
        tryVerify(() => row(b, ada) !== null && row(b, bob) !== null, 1000);

        // The menu says "Готово" with its key.
        verify(!findChild(b, "person-menu"));
        mouseClick(findChild(row(b, ada), "sidebar-ping-open"), 20, 10, Qt.RightButton);
        const menu = findChild(b, "person-menu");
        tryVerify(() => menu.opened, 1000, "no menu on a right click");
        const done = findChild(menu, "person-menu-done");
        verify(done.visible);
        compare(done.text, I18n.t("pings.menu.done"));
        compare(done.keyText, "Del");
        menu.close();
        tryVerify(() => !menu.visible, 1000);

        findChild(row(b, ada), "sidebar-ping-open").forceActiveFocus();
        keyClick(Qt.Key_Delete);
        tryVerify(() => row(b, ada) === null, 1000, "Del did not take the ask off");
        compare(AppController.personById(ada).state, "idle");
        AppController.undo();
        tryVerify(() => row(b, ada) !== null, 1000, "undo did not bring it back");

        // The answer opened from its row is read: the row goes.
        // The rows were rebuilt by the undo: the click goes to the live one.
        tryVerify(() => row(b, bob) !== null && row(b, bob).visible && row(b, bob).height > 0, 1000);
        wait(50);
        mouseClick(findChild(row(b, bob), "sidebar-ping-open"));
        tryVerify(() => row(b, bob) === null, 1000, "a read answer stays");
    }
}
