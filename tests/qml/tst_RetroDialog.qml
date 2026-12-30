import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "RetroDialog"
    when: windowShown
    visible: true
    width: 950
    height: 755

    Item { id: host; anchors.fill: parent }
    property string original: ""
    property var owners: []

    function makeProfile(name) {
        const id = AppController.createProfile(name + Date.now(), "");
        verify(!!id);
        tc.owners.push(id);
        AppController.activeProfileId = id;
        return id;
    }

    function closeOne(title) {
        const draft = AppController.newTaskDraft("todo");
        draft._isNew = true;
        draft.title = title;
        verify(AppController.saveTask(draft));
        AppController.moveTask(draft.id, "done");
        return draft.id;
    }

    function init() {
        tc.original = AppController.activeProfileId;
        tc.owners = [];
    }
    function cleanup() {
        AppController.activeProfileId = tc.original;
        for (const owner of tc.owners) AppController.deleteProfile(owner);
    }
    function dialog() {
        const d = createTemporaryQmlObject("import TodoCpp; RetroDialog {}", host);
        verify(!!d);
        d.showNow("quarter");
        tryVerify(() => d.opened);
        return d;
    }

    function test_all_profiles_opens_the_selected_owner_and_resets_before_a_new_export() {
        const a = makeProfile("A");
        closeOne("Deployment");
        const b = makeProfile("B");
        const key = closeOne("PRIVATE-MARKER");
        AppController.activeProfileId = a;
        const d = dialog();
        verify(!d.report.bragMarkdown.includes("PRIVATE-MARKER"));
        const all = findChild(d, "retro-all-profiles");
        mouseClick(all);
        tryVerify(() => d.allProfiles);
        const row = d.closedRows.find(x => x.profileId === b && x.id === key);
        verify(!!row);
        let target = "";
        d.taskActivated.connect((id, owner) => target = owner + "/" + id);
        d.openRow(row);
        compare(target, b + "/" + key);
        tryVerify(() => !d.visible);
        d.showNow();
        tryVerify(() => d.opened);
        compare(d.preset, "quarter");
        verify(!d.allProfiles);
        verify(!d.report.bragMarkdown.includes("PRIVATE-MARKER"));
        d.review();
        tryVerify(() => d.draft.opened);
        const field = findChild(d.draft, "standup-draft-text");
        verify(field.text.includes("Deployment"));
        field.text = "Approved text";
        let noteId = "";
        d.noteCreated.connect(id => noteId = id);
        findChild(d.draft, "retro-save-note").clicked();
        tryVerify(() => !!noteId);
        compare(AppController.activeProfileId, a);
        compare(AppController.noteBody(noteId), "Approved text");
    }

    function test_heatmap_keyboard_and_a_removed_task() {
        makeProfile("Review");
        const key = closeOne("Deployment");
        const d = dialog();
        const days = findChild(d, "retro-heatmap");
        verify(!!days);
        tryVerify(() => days.cells.length > 1 && days.width > 0);
        days.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Home);
        compare(days.current, 0);
        keyClick(Qt.Key_Right);
        compare(days.current, 1);
        keyClick(Qt.Key_End);
        compare(days.current, days.cells.length - 1);
        keyClick(Qt.Key_Return);
        compare(d.detailKind, "date");
        compare(d.detailDate, days.cells[days.current].date);
        const chosen = d.closedRows.find(t => t.id === key);
        verify(!!chosen);
        let opened = "";
        d.taskActivated.connect(id => opened = id);
        AppController.deleteTask(key);
        d.openRow(chosen);
        compare(opened, "");
        verify(d.visible);
        verify(!d.closedRows.find(t => t.id === key));
    }

    function test_a_recurring_meeting_opens_the_selected_occurrence() {
        const profile = makeProfile("Team");
        const day = new Date();
        const previous = new Date(day.getFullYear(), day.getMonth(), day.getDate() - 7);
        const e = AppController.newEventDraft(10, previous);
        e.title = "Rotation";
        e.profileId = profile;
        e.rrule = "FREQ=WEEKLY;COUNT=2";
        AppController.saveEvent(e);
        const d = dialog();
        d.showDay(Qt.formatDate(day, "yyyy-MM-dd"));
        const selected = d.detailRows.find(x => x.title === "Rotation");
        verify(!!selected);
        let occurrence;
        d.eventActivated.connect(o => occurrence = o);
        d.openRow(selected);
        verify(!!occurrence);
        compare(Qt.formatDate(occurrence.date, "yyyy-MM-dd"), selected.date);
        compare(occurrence.profileId, profile);
    }
}
