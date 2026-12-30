import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CalendarInput"
    visible: true
    when: windowShown
    width: 580
    height: 480
    Item { id: host; anchors.fill: parent }
    property var ids: []
    readonly property date day: new Date(2034, 5, 14)

    function meeting(title, rule) {
        const d = AppController.newEventDraft(10, tc.day);
        d.title = title;
        d.rrule = rule || "";
        AppController.saveEvent(d);
        tc.ids.push(d.id);
        return d.id;
    }
    function editor() {
        return createTemporaryQmlObject('import TodoCpp; EventEditor { width: 390; height: 390 }', host);
    }
    function cleanup() {
        for (const id of tc.ids) AppController.deleteEvent(id);
        tc.ids = [];
        AppController.clearPendingUndo();
    }

    function test_link_meeting_to_a_task_by_title_or_key_from_the_keyboard() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "TASK-FIND-894";
        d.title = "Resolve CalendarPickUnique";
        verify(AppController.saveTask(d));
        const first = tc.meeting("Task link probe");
        const second = tc.meeting("Another call");
        const panel = tc.editor();
        const link = findChild(panel, "event-task");
        const picker = findChild(panel, "event-task-picker");
        const search = findChild(panel, "event-task-find");
        const input = findChild(panel, "event-task-input");
        try {
            panel.showForId(first);
            link.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryVerify(() => input.activeFocus && search.visible);
            keyClick(Qt.Key_Tab);
            tryVerify(() => search.activeFocus);
            keyClick(Qt.Key_Return);
            tryVerify(() => picker.opened);
            const filter = findChild(picker, "work-item-filter");
            filter.text = "CalendarPickUnique";
            picker.filterNow();
            tryCompare(picker.result, "total", 1);
            keyClick(Qt.Key_Return);
            tryVerify(() => !picker.visible && link.activeFocus);
            compare(panel.taskId, d.id);
            compare(AppController.eventById(first).taskId, d.id);
            compare(AppController.eventById(first).profileId, AppController.activeProfileId);

            panel.showForId(second);
            link.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            tryVerify(() => input.activeFocus);
            input.text = d.id;
            search.clicked();
            tryVerify(() => picker.opened);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !picker.visible && input.visible && panel.opened);
            compare(input.text, d.id);
            compare(panel.taskId, "");
            input.forceActiveFocus();
            keyClick(Qt.Key_Return);
            compare(AppController.eventById(second).taskId, d.id);
        } finally {
            panel.forceClose();
            AppController.deleteTask(d.id);
        }
    }

    function test_switch_preserves_invalid_title_until_explicit_discard() {
        const first = tc.meeting("First"), second = tc.meeting("Second");
        const panel = tc.editor();
        panel.showForId(first);
        const title = findChild(panel, "event-title");
        const prompt = findChild(panel, "event-discard-prompt");
        title.text = "";
        panel.showForId(second);
        tryCompare(prompt, "opened", true);
        compare(panel.eventId, first);
        compare(AppController.eventById(first).title, "First");
        keyClick(Qt.Key_Escape);
        tryCompare(prompt, "visible", false);
        compare(title.text, "");
        title.text = "Recovered";
        panel.showForId(second);
        compare(panel.eventId, second);
        compare(AppController.eventById(first).title, "Recovered");
        title.text = "";
        verify(!panel.close());
        tryCompare(prompt, "opened", true);
        findChild(prompt, "draft-discard").clicked();
        tryCompare(panel, "opened", false);
        compare(AppController.eventById(second).title, "Second");
    }

    function test_concurrent_update_does_not_overwrite_the_same_field() {
        const id = tc.meeting("Shared");
        const panel = tc.editor();
        panel.showForId(id);
        const title = findChild(panel, "event-title");
        title.text = "Local";
        verify(AppController.updateEventDetails(id, {title:"Elsewhere"}));
        verify(!panel.flush());
        compare(title.text, "Local");
        compare(AppController.eventById(id).title, "Elsewhere");
        verify(!panel._savedShown);
        verify(!panel.close());
        const prompt = findChild(panel, "event-discard-prompt");
        tryCompare(prompt, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(prompt, "visible", false);
        panel._checkpoint();
        const key = panel._checkpointKey;
        try {
            panel.forceClose();
            panel.showForId(id);
            compare(title.text, "Local");
            verify(!panel.flush());
            compare(AppController.eventById(id).title, "Elsewhere");
        } finally {
            panel.forceClose();
            AppController.saveCaptureDraft(AppController.activeProfileId, {}, key);
        }
    }

    function test_interrupted_link_belongs_to_the_original_profile_only() {
        const owner = AppController.activeProfileId;
        const id = tc.meeting("Owner");
        const other = AppController.createProfile("Calendar input interruption", "");
        const peer = tc.meeting("Peer");
        const panel = tc.editor();
        const title = findChild(panel, "event-title");
        const link = findChild(panel, "event-task");
        const input = findChild(panel, "event-task-input");
        const picker = findChild(panel, "event-task-picker");
        const ask = findChild(panel, "event-confirm-profile");
        let checkpoint = "";
        try {
            AppController.activeProfileId = owner;
            panel.showForId(id);
            checkpoint = panel._checkpointKey;
            link.activated();
            input.text = "TASK-38";
            title.text = "";
            findChild(panel, "event-task-find").clicked();
            tryCompare(picker, "opened", true);
            AppController.activeProfileId = other;
            tryVerify(() => !panel.opened && !picker.visible);
            verify(!AppController.captureDraftFor(other, checkpoint).text);
            panel.showForId(peer);
            compare(title.text, "Peer");
            compare(input.text, "");
            compare(panel.taskId, "");
            panel.close();

            AppController.activeProfileId = owner;
            panel.showForId(id);
            compare(title.text, "");
            compare(input.text, "TASK-38");
            verify(input.visible);
            title.text = "Owner";
            panel.selectProfile(other);
            tryCompare(ask, "opened", true);
            keyClick(Qt.Key_Escape);
            tryCompare(ask, "visible", false);
            compare(panel.profileId, owner);
            compare(input.text, "TASK-38");
            compare(AppController.eventById(id).profileId, owner);

            panel.selectProfile(other);
            tryCompare(ask, "opened", true);
            findChild(ask, "event-confirm-unlink").clicked();
            tryCompare(ask, "visible", false);
            compare(AppController.eventById(id).profileId, other);
            compare(AppController.eventById(id).taskId, "");
            verify(!input.visible && !input.text);
            verify(!AppController.captureDraftFor(owner, checkpoint).text);
        } finally {
            panel.forceClose();
            AppController.activeProfileId = owner;
            if (checkpoint) AppController.saveCaptureDraft(owner, {}, checkpoint);
            AppController.deleteProfile(other);
        }
    }

    function test_task_deleted_before_or_after_linking_cannot_take_a_pending_edit_with_it() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "TASK-MISSING-48";
        d.title = "Old task";
        verify(AppController.saveTask(d));
        const id = tc.meeting("Keep notes");
        const panel = tc.editor();
        const title = findChild(panel, "event-title");
        const link = findChild(panel, "event-task");
        const input = findChild(panel, "event-task-input");
        const picker = findChild(panel, "event-task-picker");
        try {
            panel.showForId(id);
            link.activated();
            input.text = d.id;
            findChild(panel, "event-task-find").clicked();
            tryCompare(picker, "opened", true);
            AppController.deleteTask(d.id);
            picker.close();
            picker.picked(d.id);
            verify(input.visible);
            compare(input.text, d.id);
            compare(AppController.eventById(id).taskId, "");
            verify(panel._error.includes(d.id));
            AppController.undo();
            input.accepted();
            compare(AppController.eventById(id).taskId, d.id);
            title.text = "Local edit";
            AppController.deleteTask(d.id);
            compare(AppController.eventById(id).taskId, "");
            tryCompare(panel, "taskId", "");
            verify(panel.close());
            compare(AppController.eventById(id).title, "Local edit");
            compare(AppController.eventById(id).taskId, "");
        } finally {
            panel.forceClose();
            AppController.deleteTask(d.id);
        }
    }

    function test_checkpoint_follows_the_confirmed_task_link() {
        const draft = AppController.newTaskDraft("todo");
        draft._isNew = true;
        draft.title = "Original task";
        verify(AppController.saveTask(draft));
        const id = tc.meeting("Unlinked");
        const panel = tc.editor();
        panel.showForId(id);
        const previous = panel._checkpointKey;
        try {
            panel.taskId = draft.id;
            verify(panel._save("text"));
            compare(AppController.eventById(id).taskId, draft.id);
            verify(panel._checkpointKey !== previous);
            const title = findChild(panel, "event-title");
            title.text = "";
            panel._checkpoint();
            panel.forceClose();
            panel.showForId(id);
            compare(panel.taskId, draft.id);
            compare(title.text, "");
            verify(!AppController.captureDraftFor(AppController.activeProfileId, previous).text);
        } finally {
            panel._clearCheckpoint();
            panel.forceClose();
            AppController.deleteTask(draft.id);
        }
    }

    function test_move_keeps_new_room_and_never_resurrects_a_deleted_event() {
        const id = tc.meeting("Move");
        const panel = tc.editor();
        panel.showForId(id);
        verify(AppController.updateEventDetails(id, {location:"Changed elsewhere"}));
        compare(panel.applyWhen("14:00-14:30"), "");
        const moved = AppController.eventById(id);
        compare(moved.location, "Changed elsewhere");
        compare(moved.start, 14);
        AppController.deleteEvent(id);
        panel.applyWhen("16:00-16:30");
        AppController.resizeOccurrence(moved, 10, 11, "this");
        verify(!AppController.eventById(id).id);
        panel.forceClose();
        tc.ids = [];
    }

    function test_relative_day_committed_once_and_esc_cancels_the_field() {
        const id = tc.meeting("Relative");
        const panel = tc.editor();
        panel.showForId(id);
        const whenField = findChild(panel, "event-when");
        whenField.forceActiveFocus();
        whenField.text = "tomorrow 13:00";
        whenField.textEdited();
        whenField.accepted();
        whenField.editingFinished();
        compare(Qt.formatDate(AppController.eventById(id).date, "yyyy-MM-dd"), "2034-06-15");
        whenField.forceActiveFocus();
        whenField.text = "bad input";
        whenField.textEdited();
        whenField.editingFinished();
        compare(whenField.text, "bad input");
        verify(whenField.typingTime);
        panel.dismissTop();
        verify(!whenField.typingTime && panel.opened);
        panel.dismissTop();
        verify(!panel.opened);
    }

    function test_series_master_asks_before_moving_and_cancel_owns_enter() {
        const id = tc.meeting("Weekly", "FREQ=WEEKLY;COUNT=4");
        const panel = tc.editor();
        panel.showForId(id);
        panel.applyWhen("15:00-15:30");
        const ask = panel.scopePrompt;
        tryCompare(ask, "opened", true);
        verify(ask.fact.includes("2034"), ask.fact);
        const cancel = findChild(ask, "series-scope-cancel");
        cancel.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryCompare(ask, "visible", false);
        compare(AppController.eventById(id).start, 10);
        compare(panel.startHour, 10);
        panel.close();
    }
}
