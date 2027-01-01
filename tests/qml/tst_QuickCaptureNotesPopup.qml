// Quick note configuration and destination. The shared mention overlay
// and draft restoration are covered by tst_MentionAutocomplete.qml.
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

    function test_interrupted_breadcrumb_cannot_overwrite_a_newer_note() {
        const prompt = make('import TodoCpp; ContextBreadcrumbPopup {}');
        const task = AppController.newTaskDraft("todo");
        task.title = "Breadcrumb test";
        task._isNew = true;
        verify(AppController.saveTask(task));
        const owner = AppController.activeProfileId;
        const key = "capture/context/" + task.id;
        try {
            AppController.saveContextBreadcrumb(task.id, "old");
            prompt.promptFor(task.id);
            tryCompare(prompt, "opened", true);
            const field = findChild(prompt.contentItem, "context-breadcrumb-input");
            verify(field);
            field.text = "pending";
            keyClick(Qt.Key_Escape);
            tryCompare(prompt, "visible", false);
            compare(AppController.captureDraftFor(owner, key).text, "pending");
            AppController.saveContextBreadcrumb(task.id, "newer");
            for (let attempt = 0; attempt < 2; ++attempt) {
                prompt.promptFor(task.id);
                tryCompare(prompt, "opened", true);
                compare(field.text, "pending");
                compare(prompt.original, "old");
                prompt.commit();
                verify(prompt.visible, "conflict confirmation " + attempt);
                verify(prompt.warning.includes("newer"));
                compare(AppController.contextBreadcrumb(task.id, owner).note, "newer");
                if (!attempt) {
                    prompt.close();
                    tryCompare(prompt, "visible", false);
                }
            }
            prompt.commit();
            tryCompare(prompt, "visible", false);
            compare(AppController.contextBreadcrumb(task.id, owner).note, "pending");
            verify(!AppController.captureDraftFor(owner, key).text);
        } finally {
            prompt.close();
            AppController.saveCaptureDraft(owner, {}, key);
            AppController.saveContextBreadcrumb(task.id, "");
            AppController.deleteTask(task.id);
            AppController.clearPendingUndo();
        }
    }

    // Smoke test for the shared picker, mention list and editor.
    function test_smoke_load() {
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        verify(qc !== null, "QuickCaptureNotesPopup failed to instantiate");
    }

    // The popup closes through the draft-aware handler.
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

    function test_first_key_destination_and_attachment_picker_keep_the_draft() {
        const owner = AppController.activeProfileId;
        const before = AppController.quickNoteDraft();
        const label = "destination" + Date.now();
        const note = AppController.appendNoteEntry("Destination", label);
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { standalone: true }');
        const editor = editorOf(qc);
        try {
            AppController.setQuickNoteDraft("", "");
            verify(!!editor);
            qc.open();
            tryCompare(qc, "opened", true);
            verify(editor.activeFocus);
            keyClick(Qt.Key_X);
            compare(editor.text, "x");
            for (const name of ["quick-note-task-picker", "quick-note-attach-menu", "quick-note-target-menu"])
                compare(findChild(qc, name), null);

            qc.label = label;
            const target = findChild(qc, "quick-note-target");
            tryVerify(() => target.visible && target.width > 0);
            waitForRendering(target);
            mouseClick(target);
            const destination = findChild(qc, "quick-note-target-menu");
            tryCompare(destination, "opened", true);
            mouseClick(findChild(destination, "quick-note-force-new"));
            tryCompare(qc, "forceNew", true);
            tryCompare(editor, "activeFocus", true);

            mouseClick(findChild(qc, "quick-note-attach"));
            const attach = findChild(qc, "quick-note-attach-menu");
            tryCompare(attach, "opened", true);
            compare(findChild(qc, "quick-note-task-picker"), null);
            mouseClick(findChild(attach, "quick-note-attach-choose"));
            tryVerify(() => !!findChild(qc, "quick-note-task-picker")?.opened);
            const picker = findChild(qc, "quick-note-task-picker");
            keyClick(Qt.Key_Escape);
            tryCompare(picker, "visible", false);
            verify(qc.opened);
            compare(editor.text, "x");
            editor.forceActiveFocus();
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            compare(AppController.quickNoteDraft().text, "x");
            tryVerify(() => !findChild(qc, "quick-note-task-picker") && !findChild(qc, "quick-note-attach-menu"));
        } finally {
            qc.close();
            tryCompare(qc, "visible", false);
            AppController.setQuickNoteDraft(before.text || "", before.attachId || "", before.label || "", owner,
                                            !!before.forceNew, before.targetId || "");
            AppController.deleteNote(note);
            AppController.clearPendingUndo();
        }
    }

    // APP-209: Enter and Shift+Enter start a new line, Ctrl+Enter saves.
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
        compare(findChild(qc, "quick-note-save").text, I18n.t("quickNote.append"));
        qc.label = "otherprobe";
        compare(qc._targetText, I18n.t("quickNote.titleNew"));
        compare(findChild(qc, "quick-note-save").text, I18n.t("quickNote.record"));
        AppController.deleteNote(id);
        AppController.clearPendingUndo();
    }

    function test_click_saves_markdown_with_its_indent_and_line_breaks() {
        AppController.setQuickNoteDraft("", "");
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        let receipt = null;
        qc.captured.connect((title, body, task, saved) => { receipt = saved; });
        qc.open();
        tryCompare(qc, "opened", true);
        qc.forceNew = true;
        qc.attachId = "";
        const save = findChild(qc, "quick-note-save");
        verify(save && !save.enabled);
        const text = "    retry()  \n    again()  ";
        editorOf(qc).text = text;
        waitForRendering(save);
        mouseClick(save);
        tryVerify(() => !!receipt);
        try {
            const stored = AppController.noteBody(receipt.id);
            verify(stored.endsWith(text));
            compare(stored.split("\n")[receipt.line], "    retry()  ");
            verify(!AppController.quickNoteDraft().text);
        } finally {
            AppController.deleteNote(receipt.id);
            AppController.clearPendingUndo();
        }
    }

    function test_interruption_restores_only_the_original_profile_and_checks_destination() {
        const owner = AppController.activeProfileId;
        const first = AppController.appendNoteEntry("first destination", "resume");
        const other = AppController.createProfile("Notes interruption", "");
        let second = "";
        const qc = make('import TodoCpp; QuickCaptureNotesPopup { }');
        try {
            AppController.activeProfileId = owner;
            AppController.setQuickNoteDraft("", "");
            qc.open();
            tryCompare(qc, "opened", true);
            qc.label = "resume";
            editorOf(qc).text = "local pending";
            AppController.activeProfileId = other;
            tryCompare(qc, "visible", false);
            qc.open();
            tryCompare(qc, "opened", true);
            compare(editorOf(qc).text, "");
            qc.close();
            AppController.activeProfileId = owner;
            compare(AppController.quickNoteDraft().targetId, first);
            second = AppController.appendNoteEntry("new destination", "different");
            qc.open();
            tryCompare(qc, "opened", true);
            compare(editorOf(qc).text, "local pending");
            verify(qc._targetMoved);
            const keepFocus = findChild(qc, "quick-note-save");
            keepFocus.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            compare(AppController.quickNoteDraft().text, "local pending");
            compare(AppController.quickNoteDraft().targetId, first);
            qc.open();
            tryCompare(qc, "opened", true);
            verify(qc._targetMoved, "Esc must not acknowledge a change of destination");
        } finally {
            qc.close();
            AppController.activeProfileId = owner;
            AppController.setQuickNoteDraft("", "");
            if (second) AppController.deleteNote(second);
            AppController.deleteNote(first);
            if (other) AppController.deleteProfile(other);
            AppController.clearPendingUndo();
        }
    }
}
