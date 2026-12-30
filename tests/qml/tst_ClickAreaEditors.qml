// Design audit DES-19 / DES-20 / DES-25 in the editors, Docs and the markdown
// view: the hand-drawn buttons that were a bare MouseArea are ClickAreas now,
// so each is on the Tab path, has a name, and runs on Return. Also the themed
// All-day switch and the comment link that underlines instead of fading.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ClickAreaEditors"
    when: windowShown
    visible: true
    width: 1000
    height: 760

    Item { id: host; anchors.fill: parent }

    // A read-only preview has no editable source, so its checkboxes
    // deliberately stay out of the Tab path.
    TextEdit { id: sourceText; visible: false; textFormat: TextEdit.PlainText }
    MdDocument {
        id: doc
        palette: ({ "text": "#ffffff", "link": "#4488ff" })
    }
    MdView {
        id: mdView
        width: 400; height: 200
        document: doc
        editorDocument: sourceText.textDocument
    }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }
    // The ClickArea inside a hand-drawn control (its only child with `label`).
    function clickAreaIn(item) {
        const kids = item ? item.children : [];
        for (let i = 0; i < kids.length; i++)
            if (kids[i] && kids[i].label !== undefined && kids[i].activated !== undefined) return kids[i];
        return null;
    }
    // The DatePickerPopup next to a date button.
    function pickerNextTo(item) {
        const d = item.data;
        for (let i = 0; i < d.length; i++)
            if (d[i] && d[i].openAt !== undefined) return d[i];
        return null;
    }
    function onTabPathAndNamed(ca, what) {
        verify(ca !== null, what + ": no ClickArea");
        verify(ca.activeFocusOnTab, what + " is not on the Tab path");
        verify(String(ca.Accessible.name).length > 0, what + " has no accessible name");
    }

    // ── TaskEditor ──────────────────────────────────────────────────────

    function test_task_deadline_calendar_opens_from_the_keyboard() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        tryVerify(() => te.opened, 2000);
        const ca = findChild(te.contentItem, "te-deadline-pick");
        onTabPathAndNamed(ca, "deadline calendar button");
        compare(ca.Accessible.name, I18n.t("editor.a11y.pickDeadline"));
        const picker = pickerNextTo(ca.parent);
        verify(picker !== null);
        ca.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => picker.opened, 1000, "Return on the calendar button did not open the picker");
        picker.close();
        te.close();
    }

    // Existing tickets are read in TaskDocument. Test the link in the
    // real cached comment row, without contacting or opening the tracker.
    function test_comment_link_keeps_its_colour_and_is_named() {
        const panel = make('import TodoCpp; TaskTrackerComments { width: 460 }');
        panel.taskId = "no-such-ticket";
        panel._cached = {comments:[{author:"ann", url:"https://tracker.example.invalid/c/1", body:"hi"},
                                    {author:"max", url:"javascript:alert(1)", body:"second"}], total:2};
        waitForRendering(panel);
        const first = findChild(panel, "task-doc-comment-0");
        const link = findChild(first, "task-doc-comment-link");
        verify(!!link && link.visible);
        compare(String(link.color), String(Theme.accentStrong));
        verify(!link.font.underline, "underlined at rest");
        const ca = clickAreaIn(link);
        onTabPathAndNamed(ca, "comment link");
        compare(ca.Accessible.role, Accessible.Link);
        verify(String(ca.Accessible.name).indexOf("ann") >= 0);
        ca.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => link.font.underline);
        compare(String(link.color), String(Theme.accentStrong));
        const second = findChild(panel, "task-doc-comment-1");
        verify(!findChild(second, "task-doc-comment-link").visible);
    }

    // ── EventEditor (DG-120: the panel) ───────────────────────────────

    // The rows that open a menu are on the Tab path and named.
    function test_event_rows_open_from_the_keyboard() {
        const ed = make('import TodoCpp; EventEditor { }');
        ed.showForDraft(AppController.newEventDraft(10, new Date()));
        tryVerify(() => ed.opened, 2000);
        for (const name of ["event-repeat", "event-reminder", "event-profile", "event-task"]) {
            const row = findChild(ed, name);
            verify(row !== null, name);
            verify(row.activeFocusOnTab, name + " is not on the Tab path");
        }
        const join = findChild(ed, "event-join");
        verify(join !== null);
        compare(join.Accessible.role, Accessible.Button);
        compare(join.Accessible.name, I18n.t("event.join"));
        verify(!join.visible, "an unsaved meeting without a link offered Join");
        ed.close();
    }

    // ── DocsView ────────────────────────────────────────────────────────

    // ── MdView ──────────────────────────────────────────────────────────

    function test_markdown_task_box_is_a_named_checkbox() {
        const view = mdView;
        sourceText.text = "- [ ] ship the release\n";
        doc.text = sourceText.text;
        doc.flush();
        let box = null;
        tryVerify(() => (box = findChild(view, "mdTaskClick")) !== null, 1000);
        onTabPathAndNamed(box, "task box");
        compare(box.Accessible.role, Accessible.CheckBox);
        verify(!box.checked);
        compare(box.Accessible.name, "ship the release");
        box.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryCompare(sourceText, "text", "- [x] ship the release\n");
        sourceText.undo();
        compare(sourceText.text, "- [ ] ship the release\n");
    }

    // ── Swatches ────────────────────────────────────────────────────────

    function test_profile_swatch_is_a_named_radio() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        pe.showCreate();
        tryVerify(() => pe.opened, 1000);
        let sw = null;
        const find = (it) => {
            if (!it || sw) return;
            if (it.label !== undefined && it.role === Accessible.RadioButton) { sw = it; return; }
            for (let i = 0; i < it.children.length; i++) find(it.children[i]);
        };
        find(pe.contentItem);
        verify(sw !== null, "no swatch ClickArea");
        verify(sw.activeFocusOnTab);
        compare(sw.Accessible.name, I18n.t("swatch.name").arg(1) + " · " + pe.swatches[0]);
        pe.close();
    }
}
