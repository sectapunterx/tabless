// MentionAutocomplete (qml/MentionAutocomplete.qml) contract tests.
//
// Drives the trigger-range parser, the people/ticket suggestion filters and
// the in-place accept() against a live AppController (people + tasks). The
// capture cases also check the overlay lifetime and persisted draft.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "MentionAutocomplete"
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

    function makeAc() {
        return make('import TodoCpp; MentionAutocomplete { }');
    }

    function makeField() {
        return make('import QtQuick.Controls; TextField { width: 220 }');
    }

    function findById(list, id) {
        for (let i = 0; i < list.length; ++i)
            if (list[i].id === id) return list[i];
        return null;
    }

    // ── smoke + defaults ──────────────────────────────────────────────

    function test_smoke_load() {
        const ac = makeAc();
        verify(ac !== null, "MentionAutocomplete failed to instantiate");
        compare(ac.maxRows, 8);
        compare(ac.enablePeople, true);
        compare(ac.enableTickets, true);
        compare(ac._suggestions.length, 0);
        compare(ac._trigger, "");
        compare(ac.isOpen, false);   // no suggestions → closed
    }

    // ── _currentTriggerRange(): the caret-walk parser ────────────────

    // "@" mid-text after a space → people trigger, correct span + prefix.
    function test_trigger_range_person_midtext() {
        const ac = makeAc();
        const f = makeField();
        f.text = "hi @jo";       // @ at index 3, prefix "jo"
        f.cursorPosition = 6;
        ac.target = f;

        const r = ac._currentTriggerRange();
        verify(r !== null, "@jo must be recognised as a trigger");
        compare(r.trigger, "@");
        compare(r.start, 3);     // index of the '@'
        compare(r.end, 6);       // caret
        compare(r.prefix, "jo");
    }

    // Trigger at the very start of the document (no lead char to inspect).
    function test_trigger_range_at_start_of_text() {
        const ac = makeAc();
        const f = makeField();
        f.text = "@bo";
        f.cursorPosition = 3;
        ac.target = f;

        const r = ac._currentTriggerRange();
        verify(r !== null, "@bo at start must be recognised");
        compare(r.trigger, "@");
        compare(r.start, 0);
        compare(r.end, 3);
        compare(r.prefix, "bo");
    }

    // "#" ticket trigger after whitespace.
    function test_trigger_range_ticket() {
        const ac = makeAc();
        const f = makeField();
        f.text = "see #he";      // # at index 4, prefix "he"
        f.cursorPosition = 7;
        ac.target = f;

        const r = ac._currentTriggerRange();
        verify(r !== null, "#he must be recognised as a ticket trigger");
        compare(r.trigger, "#");
        compare(r.start, 4);
        compare(r.end, 7);
        compare(r.prefix, "he");
    }

    // A '@' glued to a preceding handle char (an e-mail) must NOT trigger —
    // the lead char before '@' is 'a', not whitespace/punctuation.
    function test_trigger_range_rejects_email_lead() {
        const ac = makeAc();
        const f = makeField();
        f.text = "mail a@b";     // '@' at 6, lead char 'a' at 5
        f.cursorPosition = 8;
        ac.target = f;

        verify(ac._currentTriggerRange() === null,
               "a@b (e-mail) must not open the mention dropdown");
    }

    // enablePeople / enableTickets gate the corresponding trigger to null.
    function test_trigger_range_respects_enable_flags() {
        const ac = makeAc();
        const f = makeField();
        ac.target = f;

        ac.enablePeople = false;
        f.text = "@jo";
        f.cursorPosition = 3;
        verify(ac._currentTriggerRange() === null,
               "@ trigger must be suppressed when enablePeople is false");

        ac.enablePeople = true;
        ac.enableTickets = false;
        f.text = "#he";
        f.cursorPosition = 3;
        verify(ac._currentTriggerRange() === null,
               "# trigger must be suppressed when enableTickets is false");
    }

    // No trigger char / no target → null range and refresh() clears cleanly.
    function test_trigger_range_and_refresh_null_cases() {
        const ac = makeAc();

        // No target at all.
        verify(ac._currentTriggerRange() === null, "null target → null range");
        ac.refresh();
        compare(ac._suggestions.length, 0, "refresh with no target clears suggestions");

        // Target with plain text, no @/# before the caret.
        const f = makeField();
        f.text = "plain text";
        f.cursorPosition = 5;
        ac.target = f;
        verify(ac._currentTriggerRange() === null, "plain text → null range");
        ac.refresh();
        compare(ac._suggestions.length, 0, "refresh with no trigger clears suggestions");
    }

    // ── _peopleSuggestions() / _ticketSuggestions(): filter + role mapping ──

    // A person is matched by id-prefix and name-substring, and the returned
    // {id,name} reads the right roles (id=UserRole+1, name=UserRole+2). A
    // role swap would surface here.
    function test_people_suggestions_match_and_roles() {
        const pid = "acatokp.one";
        const pname = "AcatokpNamedPerson";
        AppController.deletePerson(pid);   // clear any leftover from a prior run
        AppController.savePerson({ _isNew: true, id: pid, name: pname, state: "todo" });

        const ac = makeAc();

        // id-prefix match (query is pre-lowercased by the contract).
        let out = ac._peopleSuggestions("acatokp");
        let hit = findById(out, pid);
        verify(hit !== null, "person not found by id-prefix query");
        compare(hit.name, pname, "name role (UserRole+2) mismapped");

        // name-substring match on a token unique to the name.
        out = ac._peopleSuggestions("named");
        verify(findById(out, pid) !== null, "person not found by name-substring query");

        // A non-matching query excludes the person.
        out = ac._peopleSuggestions("zzznomatchzzz");
        verify(findById(out, pid) === null, "non-matching query must not return the person");

        AppController.deletePerson(pid);
    }

    // A ticket is matched by title-substring, and the entry's `name` field
    // carries the TITLE (tasks role UserRole+2 = TitleRole).
    function test_ticket_suggestions_match_and_roles() {
        const draft = AppController.newTaskDraft("todo");
        draft.title = "EtprobeUniqueTicket";
        AppController.saveTask(draft);
        const tid = draft.id;
        verify(tid && tid.length > 0, "saved task must expose an id");

        const ac = makeAc();

        let out = ac._ticketSuggestions("etprobe");
        let hit = findById(out, tid);
        verify(hit !== null, "ticket not found by title-substring query");
        compare(hit.name, "EtprobeUniqueTicket", "ticket entry.name must carry the title");

        out = ac._ticketSuggestions("zzznomatchzzz");
        verify(findById(out, tid) === null, "non-matching query must not return the ticket");

        AppController.deleteTask(tid);
    }

    // ── refresh(): wires the parser to the suggestion source ─────────

    // Typing "@<prefix>" against a real person populates _suggestions, sets
    // the live trigger and resets the selection to the top. Reads plain
    // properties only, so it does not depend on the popup actually opening.
    function test_refresh_populates_people_trigger() {
        const pid = "brefreshp.one";
        AppController.deletePerson(pid);
        AppController.savePerson({ _isNew: true, id: pid, name: "BrefreshpPerson", state: "todo" });

        const ac = makeAc();
        const f = makeField();
        f.text = "@brefreshp";
        f.cursorPosition = f.text.length;
        ac.target = f;

        ac.refresh();
        compare(ac._trigger, "@", "refresh must record the active trigger");
        compare(ac._selectedIdx, 0, "refresh must reset the selection to the top");
        verify(ac._suggestions.length >= 1, "refresh must populate suggestions");
        verify(findById(ac._suggestions, pid) !== null, "the typed person must be suggested");

        ac.dismiss();
        AppController.deletePerson(pid);
    }

    // ── open-state behaviours (moveSelection / accept require isOpen) ──

    function test_overlay_follows_field_visibility_and_enablement() {
        const f = makeField();
        const ac = makeAc();
        f.text = "@samprobe";
        f.cursorPosition = f.length;
        ac.target = f;
        ac.refresh();
        tryVerify(() => ac.isOpen);
        ac.moveSelection(1);
        f.visible = false;
        tryCompare(ac, "visible", false);
        compare(ac.navigated, false);
        ac.refresh();
        compare(ac._suggestions.length, 0);
        f.visible = true;
        verify(!ac.isOpen);
        ac.refresh();
        tryVerify(() => ac.isOpen);
        f.enabled = false;
        tryCompare(ac, "visible", false);
        compare(f.text, "@samprobe");
    }

    function test_capture_close_clears_the_overlay_but_keeps_the_draft_data() {
        return [
            {tag: "task", notes: false, input: "qc-input"},
            {tag: "note", notes: true, input: "quicknote-editor"}
        ];
    }

    function test_capture_close_clears_the_overlay_but_keeps_the_draft(data) {
        const dialog = make(data.notes ? 'import TodoCpp; QuickCaptureNotesPopup { }'
                                       : 'import TodoCpp; QuickCapturePopup { }');
        const owner = AppController.activeProfileId;
        const text = "Review @samprobe";
        dialog.open();
        tryCompare(dialog, "opened", true);
        const field = findChild(dialog, data.input);
        const ac = findChild(dialog, "mention-autocomplete");
        verify(!!field && !!ac);
        field.text = text;
        field.cursorPosition = text.length;
        tryVerify(() => ac.isOpen);
        dialog.close();
        tryCompare(dialog, "visible", false);
        tryCompare(ac, "visible", false);
        compare(ac._suggestions.length, 0);
        if (data.notes) {
            compare(AppController.quickNoteDraft().text, text);
            AppController.setQuickNoteDraft("", "", "", owner);
        } else {
            compare(AppController.captureDraftFor(owner).text, text);
            AppController.saveCaptureDraft(owner, {});
        }
    }

    // Move within the bounds of a dropdown containing at least two matches.
    function test_move_selection_clamps_when_open() {
        const a = "cmovep.aaa", b = "cmovep.bbb";
        AppController.deletePerson(a);
        AppController.deletePerson(b);
        AppController.savePerson({ _isNew: true, id: a, name: "CmovepAaa", state: "todo" });
        AppController.savePerson({ _isNew: true, id: b, name: "CmovepBbb", state: "todo" });

        const ac = makeAc();
        const f = makeField();
        f.text = "@cmovep";
        f.cursorPosition = f.text.length;
        ac.target = f;
        ac.refresh();

        // The visible binding follows _suggestions; the popup opens in the
        // shown test window (proven by the DatePickerPopup/PersonEditor suites).
        tryVerify(function() { return ac.isOpen; }, 3000, "dropdown did not open");
        const n = ac._suggestions.length;
        verify(n >= 2, "expected at least two matching people");

        ac.moveSelection(+1);
        compare(ac._selectedIdx, 1, "down must advance the selection");
        ac.moveSelection(+50);
        compare(ac._selectedIdx, n - 1, "down must clamp at the last row");
        ac.moveSelection(-50);
        compare(ac._selectedIdx, 0, "up must clamp at the first row");

        ac.dismiss();
        AppController.deletePerson(a);
        AppController.deletePerson(b);
    }

    // accept() rewrites the trigger span in place with the canonical "@<id> "
    // and lands the caret after the insert (HEAP-65: edit via remove()+insert(),
    // never a whole-text reassignment).
    function test_accept_inserts_canonical_id_in_place() {
        const pid = "daccept.person";
        AppController.deletePerson(pid);
        AppController.savePerson({ _isNew: true, id: pid, name: "DacceptPerson", state: "todo" });

        const ac = makeAc();
        const f = makeField();
        f.text = "hi @daccept end";   // '@' at 3, prefix "daccept" ends at 11
        f.cursorPosition = 11;
        ac.target = f;
        ac.refresh();

        tryVerify(function() { return ac.isOpen; }, 3000, "dropdown did not open");
        verify(findById(ac._suggestions, pid) !== null, "the typed person must be the sole match");
        compare(ac._selectedIdx, 0);

        const ok = ac.accept();
        verify(ok, "accept must report success when a suggestion is committed");
        compare(f.text, "hi @daccept.person  end",
                "accept must splice the canonical id in place, keeping the tail");
        compare(f.cursorPosition, 19,
                "caret must land after the inserted mention, not at 0");
        compare(ac._suggestions.length, 0, "accept must clear the live suggestion list");
        compare(ac._trigger, "", "accept must clear the live trigger");

        AppController.deletePerson(pid);
    }

    // ── logins made of the name, and "@first last" with a space ─────

    function savePeople(list) {
        for (let i = 0; i < list.length; ++i) {
            AppController.deletePerson(list[i].id);
            AppController.savePerson({ _isNew: true, id: list[i].id, name: list[i].name, state: "todo" });
        }
    }
    function deletePeople(list) {
        for (let i = 0; i < list.length; ++i) AppController.deletePerson(list[i].id);
    }

    function test_duplicate_names_insert_the_selected_address_in_notes() {
        const people = [{id: "eml-pay", name: "Dotted Reviewer"}, {id: "eml-core", name: "Dotted Reviewer"}];
        savePeople(people);
        const ac = makeAc(), f = makeField();
        try {
            ac.target = f;
            ac.insertNames = true;
            f.y = tc.height - f.height - 2;
            f.x = tc.width - f.width;
            f.text = "@dotted";
            f.cursorPosition = f.length;
            ac.refresh();
            tryVerify(() => ac.opened);
            verify(ac.x >= 0 && ac.x + ac.width <= tc.width);
            verify(ac.y + ac.height <= f.y + f.cursorRectangle.y, "do not cover the last line");
            const index = ac._suggestions.findIndex(p => p.id === people[1].id);
            verify(index >= 0);
            ac.moveSelection(index);
            verify(ac.accept());
            compare(f.text, "@eml-core ");
            compare(AppController.personIdForHandle(f.text.trim()), people[1].id);
        } finally { deletePeople(people); }
    }

    function test_expired_suggestion_does_not_replace_new_text_or_create_a_contact() {
        const person = {id: "eml-stale", name: "Distant Stale"};
        savePeople([person]);
        const ac = makeAc(), f = makeField();
        try {
            ac.target = f;
            f.text = "@distant";
            f.cursorPosition = f.length;
            ac.refresh();
            tryVerify(() => ac.opened);
            f.text = "@changed";
            f.cursorPosition = f.length;
            verify(!ac.accept(true));
            compare(f.text, "@changed");
            f.text = "@distant";
            f.cursorPosition = f.length;
            ac.refresh();
            tryVerify(() => ac.opened);
            AppController.deletePerson(person.id);
            verify(!ac.accept(true));
            compare(f.text, "@distant");
            verify(!AppController.personById(person.id).id);
        } finally { deletePeople([person]); }
    }

    // "@r.losev" finds Роман Лосев though his id is something else; the
    // login another Losev shares lists both, "@roman" only him.
    function test_login_handle_suggests_the_person() {
        const roman = { id: "eml-roman", name: "Роман Лосев" };
        const ruslan = { id: "eml-ruslan", name: "Руслан Лосев" };
        savePeople([roman, ruslan]);

        const ac = makeAc();
        const f = makeField();
        ac.target = f;
        f.text = "ping @r.losev";
        f.cursorPosition = f.text.length;
        ac.refresh();
        verify(findById(ac._suggestions, roman.id) !== null, "@r.losev must suggest Роман Лосев");
        verify(findById(ac._suggestions, ruslan.id) !== null, "@r.losev fits Руслан Лосев too");

        f.text = "ping @roman";
        f.cursorPosition = f.text.length;
        ac.refresh();
        verify(findById(ac._suggestions, roman.id) !== null);
        verify(findById(ac._suggestions, ruslan.id) === null, "@roman must leave Руслан out");

        f.text = "ping @r.lo";
        f.cursorPosition = f.text.length;
        ac.refresh();
        verify(findById(ac._suggestions, roman.id) !== null, "a login being typed must suggest");

        ac.dismiss();
        deletePeople([roman, ruslan]);
    }

    // "@roman losev" keeps suggesting across the space, and accept() replaces
    // the whole typed range — both words — with the canonical "@<id> ".
    function test_two_words_suggest_and_accept_replaces_the_range() {
        const roman = { id: "eml-roman2", name: "Роман Лосев" };
        savePeople([roman]);

        const ac = makeAc();
        const f = makeField();
        ac.target = f;
        f.text = "hi @roman losev end";   // '@' at 3, query ends at 15
        f.cursorPosition = 15;

        const r = ac._currentTriggerRange();
        verify(r !== null, "@roman losev must stay one mention");
        compare(r.start, 3);
        compare(r.end, 15);
        compare(r.prefix, "roman losev");

        ac.refresh();
        tryVerify(function() { return ac.isOpen; }, 3000, "dropdown did not open");
        compare(ac._suggestions[0].id, roman.id, "the exact name must rank first");
        verify(ac.accept());
        compare(f.text, "hi @eml-roman2  end");
        compare(f.cursorPosition, 4 + roman.id.length + 1);

        // Cyrillic words find him as well.
        f.text = "@роман лос";
        f.cursorPosition = f.text.length;
        ac.refresh();
        verify(findById(ac._suggestions, roman.id) !== null, "@роман лос must suggest him");

        ac.dismiss();
        deletePeople([roman]);
    }

    // A space only extends the query while it still matches someone: after a
    // word nobody has, or a bare trailing space, the list is closed.
    function test_space_after_non_matching_word_closes() {
        const roman = { id: "eml-roman3", name: "Роман Лосев" };
        savePeople([roman]);

        const ac = makeAc();
        const f = makeField();
        ac.target = f;

        f.text = "@roman zavtra";
        f.cursorPosition = f.text.length;
        ac.refresh();
        verify(findById(ac._suggestions, roman.id) === null);
        compare(ac.isOpen, false, "a second word nobody has must close the list");

        f.text = "@zzqxnobody l";
        f.cursorPosition = f.text.length;
        ac.refresh();
        compare(ac._suggestions.length, 0);
        compare(ac.isOpen, false);

        // "@eml-roman3 " as accept() leaves it: the space ends the mention.
        f.text = "@eml-roman3 ";
        f.cursorPosition = f.text.length;
        verify(ac._currentTriggerRange() === null, "a bare trailing space must end the mention");

        // Two spaces are never one mention.
        f.text = "@roman losev x";
        f.cursorPosition = f.text.length;
        const r = ac._currentTriggerRange();
        verify(r === null || r.prefix.indexOf(" ") < 0, "a query holds one space at most");

        ac.dismiss();
        deletePeople([roman]);
    }

    // When closed, accept() is a no-op returning false, moveSelection does not
    // touch the selection, and dismiss() resets the transient state.
    function test_accept_and_move_noop_when_closed() {
        const ac = makeAc();
        compare(ac.isOpen, false);

        compare(ac.accept(), false, "accept must return false while closed");
        ac.moveSelection(+1);
        compare(ac._selectedIdx, 0, "moveSelection must be inert while closed");

        ac.dismiss();
        compare(ac._suggestions.length, 0);
        compare(ac._trigger, "");
    }
}
