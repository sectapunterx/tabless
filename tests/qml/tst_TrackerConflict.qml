// Tracker conflicts and filter changes, as the user sees them (audit INT-1,
// INT-4). A card both sides edited carries a conflict marker; the editor shows
// the tracker's version with "Use tracker version" / "Keep mine". A card left
// behind by a filter change says so quietly instead of "not in tracker".
//
// Driven with hand-built task objects, so nothing here syncs.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TrackerConflict"
    when: windowShown
    visible: true
    width: 520
    height: 700

    Item { id: host; anchors.fill: parent }

    Component {
        id: cardComp
        TaskCard { width: 360 }
    }

    function ticketTask(extra) {
        const t = {
            id: "github-77",
            title: "mine",
            desc: "local body",
            priority: "P1",
            status: "todo",
            labels: [],
            _isNew: false,
            ticket: {
                provider: "github",
                key: "#77",
                url: "https://github.com/acme/web/issues/77",
                conflict: true,
                conflicts: ["title", "priority"],
                remoteTitle: "theirs",
                remoteBody: "tracker body",
                remotePriority: "P3"
            }
        };
        for (const k in (extra || {})) t.ticket[k] = extra[k];
        return t;
    }

    function test_card_shows_a_conflict_marker() {
        const card = cardComp.createObject(host, { task: ticketTask() });
        verify(card !== null);
        const mark = findChild(card, "tc-mark");
        verify(mark !== null, "no conflict marker on the card");
        verify(mark.visible && mark.conflict, "a conflicting card looks in sync");
        verify(mark.text.indexOf(I18n.t("taskcard.mark.resolve")) >= 0, "no way to resolve it from the card");
        card.destroy();
    }

    function test_out_of_scope_card_is_not_called_gone() {
        const card = cardComp.createObject(host, { task: ticketTask({ conflict: false, outOfScope: true, gone: false }) });
        const mark = findChild(card, "tc-mark");
        verify(mark.visible && mark.outOfScope, "an out-of-scope card has no marker");
        verify(!mark.gone && !mark.pending, "an out-of-scope card reads as gone/unsynced");
        verify(!mark.conflict);
        verify(findChild(card, "tc-dashed").visible, "the card is not dashed");
        card.destroy();
    }

    // A3-8: the task document says the ticket is in conflict, with the
    // tracker's version and the same two ways out the editor has.
    function test_document_shows_the_conflict() {
        const doc = createTemporaryQmlObject('import TodoCpp; TaskDocument { width: 480; height: 600 }', host);
        verify(doc !== null);
        verify(doc.hasConflictOf(ticketTask()));
        const rows = doc.conflictRowsOf(ticketTask());
        compare(rows.length, 2);
        compare(rows[0].value, "theirs");
        compare(rows[1].value, "P3");
        verify(!doc.hasConflictOf(ticketTask({ conflict: false })));
        verify(!doc.hasConflictOf({ id: "x", title: "plain" }));
        verify(findChild(doc, "task-doc-conflict") !== null);
        verify(findChild(doc, "task-doc-conflict-use-tracker") !== null);
        verify(findChild(doc, "task-doc-conflict-keep-mine") !== null);
    }
}

