// Load-smoke, config-contract and function-contract tests for the Notes
// quick-capture popup (qml/QuickCaptureNotesPopup.qml). The component exposes
// no objectName on any child, so input-driven paths are intentionally omitted.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "QuickCaptureNotesPopup"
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

    // Smoke: the whole tree instantiates — MentionAutocomplete, PillButton,
    // Theme.* / I18n.t(...) bindings and the discard-confirm child popup all
    // resolve. A renamed property or missing type would return null here.
    function test_smoke_load() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        verify(qc !== null, "QuickCaptureNotesPopup failed to instantiate");
    }

    // Config contract: the popup must stay modal and must NOT auto-close — it
    // owns all key handling so the Esc→discard-confirm flow can intercept Esc
    // (source comment, qml/QuickCaptureNotesPopup.qml:19-21).
    function test_popup_config_contract() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        compare(qc.modal, true, "notes popup must be modal");
        compare(qc.closePolicy, Popup.NoAutoClose,
                "must not auto-close on Escape/outside-click");
        compare(qc.padding, Theme.sp2xl, "the card's own padding (R4-075)");
        const overlay = host.Overlay.overlay;
        verify(overlay && overlay.width > 0);
        compare(qc.width, Math.min(Theme.px(600), overlay.width - 2 * Theme.spSm),
                "prefer 600px but keep both window margins on narrow hosts");
        qc.open();
        tryCompare(qc, "opened", true);
        verify(qc.x >= Theme.spSm && qc.x + qc.width <= overlay.width - Theme.spSm);
        qc.close();
    }

    // _submit() on an empty editor is a silent no-op: it hits the
    // body.trim().length === 0 guard and closes without appending a note
    // (qml/QuickCaptureNotesPopup.qml:30-40). Confirms editor/root ids resolve
    // and no spurious entry lands in AppController.notesState.
    function test_submit_empty_is_noop() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        const before = AppController.notesState;
        qc._submit();                       // editor.text defaults to ""
        compare(AppController.notesState, before,
                "empty submit must not append a note entry");
        verify(!qc.opened, "empty submit must leave the popup closed");
    }

    // _maybeDiscard() on an empty editor closes silently instead of opening the
    // discard-confirm popup (qml/QuickCaptureNotesPopup.qml:42-48). No note is
    // written and the call must not throw.
    function test_maybe_discard_empty_is_noop() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        const before = AppController.notesState;
        qc._maybeDiscard();                 // editor.text defaults to ""
        compare(AppController.notesState, before,
                "discard on empty editor must not touch notesState");
        verify(!qc.opened, "empty discard must leave the popup closed");
    }
    function editorOf(qc) {
        const walk = function (it) {
            if (!it) return null;
            if (it.objectName === "quicknote-editor") return it;
            const kids = it.children || [];
            for (let i = 0; i < kids.length; i++) { const r = walk(kids[i]); if (r) return r; }
            if (it.contentItem && it.contentItem !== it) return walk(it.contentItem);
            return null;
        };
        return walk(qc.contentItem);
    }

    // APP-209: the same keys as the task capture — Enter and Shift+Enter
    // start a new line, Ctrl+Enter saves.
    function test_enter_is_a_new_line_and_ctrl_enter_saves() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        let saved = null;
        qc.captured.connect(function (title, body) { saved = body; });
        qc.open();
        tryVerify(function () { return qc.opened; });
        const ed = editorOf(qc);
        verify(ed !== null);
        ed.forceActiveFocus();
        ed.text = "qc-note-probe";
        ed.cursorPosition = ed.text.length;
        keyClick(Qt.Key_Return);
        verify(qc.opened, "Enter saved the note");
        keyClick(Qt.Key_A);
        keyClick(Qt.Key_Return, Qt.ShiftModifier);
        verify(qc.opened, "Shift+Enter saved the note");
        keyClick(Qt.Key_B);
        compare(ed.text, "qc-note-probe
a
b");
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryVerify(function () { return !qc.opened; });
        compare(saved, "qc-note-probe a b");
    }

    // R2-069: the draft and its task outlive the popup (and the app): Esc
    // keeps them in settings.quickNoteDraft, a new popup brings them back,
    // saving clears them.
    function test_draft_survives_a_new_popup_and_clears_on_save() {
        AppController.setQuickNoteDraft("", "");
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        qc.open();
        tryVerify(function () { return qc.opened; });
        const ed = editorOf(qc);
        ed.forceActiveFocus();
        ed.text = "qc-draft-probe";
        qc.attachId = "APP-DRAFT";
        qc.label = "review";
        keyClick(Qt.Key_Escape);
        tryVerify(function () { return !qc.opened; });
        compare(AppController.quickNoteDraft().text, "qc-draft-probe");
        qc.destroy();

        const again = make('import TodoCpp; QuickCaptureNotesPopup { }');
        again.open();
        tryVerify(function () { return again.opened; });
        compare(editorOf(again).text, "qc-draft-probe");
        compare(again.attachId, "APP-DRAFT");
        compare(again.label, "review");
        again.attachId = "";
        again._submit();
        tryVerify(function () { return !again.opened; });
        verify(!AppController.quickNoteDraft().text, "a saved note leaves no draft");
    }

    function test_changing_destination_does_not_redirect_a_pending_entry() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        const first = AppController.appendNoteEntry("first probe", "probe");
        qc.open();
        tryCompare(qc, "opened", true);
        qc.attachId = "";
        qc.label = "probe";
        const ed = editorOf(qc);
        ed.text = "pending probe";
        const other = AppController.appendNoteEntry("other probe", "newlabel");
        qc._submit();
        verify(qc.opened);
        verify(qc._targetMoved);
        compare(ed.text, "pending probe");
        let receipt = null;
        qc.captured.connect((title, body, task, saved) => { receipt = saved; });
        qc._submit();
        verify(receipt && receipt.id !== first && receipt.id !== other);
        compare(AppController.noteBody(receipt.id).split("\n")[receipt.line], "pending probe");
        AppController.deleteNote(first);
        AppController.deleteNote(other);
        AppController.deleteNote(receipt.id);
        AppController.clearPendingUndo();
    }

    // APP-320: the header says where the note goes: on in the last one, or
    // a new one under another label.
    function test_the_label_picks_where_it_goes() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        const id = AppController.appendNoteEntry("popup target probe", "popprobe");
        qc.label = "popprobe";
        compare(qc._targetText, I18n.t("quickNote.titleInto").arg("popup target probe"));
        qc.label = "otherprobe";
        compare(qc._targetText, I18n.t("quickNote.titleNew"));
        AppController.deleteNote(id);
        AppController.clearPendingUndo();
    }
}
