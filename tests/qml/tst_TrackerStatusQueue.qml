import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TrackerStatusQueue"
    width: 800
    height: 640
    visible: true
    when: windowShown
    Item { id: host; anchors.fill: parent }
    Component {
        id: queueComponent
        TrackerStatusQueue {
            controller: QtObject {
                property string activeProfileId: "engineering"
                signal activeProfileChanged()
                onActiveProfileIdChanged: activeProfileChanged()
                property var revisions: ({ a: "1", b: "2", c: "3", d: "4" })
                property var skipped: []
                property var sent: []
                property string account: "Team A"
                function taskTrackerConnection(id) { return { label: account }; }
                function externalUrlFor(id) { return "https://tracker.test/browse/" + id; }
                function trackerStatusKey(id) { return revisions[id] || ""; }
                function discardTrackerPush(id) { skipped = skipped.concat([id]); }
                function confirmTrackerPush(id, address, outside) { sent = sent.concat([{id, address, outside}]); }
                function submitJiraTransition(id, address, choice, values) { sent = sent.concat([{id, address, choice, values}]); }
                signal mrRevisionChanged()
                signal jiraTransitionFinished(string id, string address, string error)
                signal jiraFormPeopleFound(string request, var users, string error)
                signal trackerWriteAsk(string id, string key, string title, string name, string providerId, string from, string to)
                signal jiraTransitionReady(string id, string address, var form)
                signal trackerPushNeedsConfirm(string id, string key, string title, string name, string from, string to)
            }
        }
    }

    function test_second_move_replaces_the_visible_question_and_rechecks_at_click() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        api.trackerWriteAsk("a", "GL-1", "Task", "GitLab", "gitlab", "open", "closed");
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        api.revisions.a = "next";
        const target = "Very long open status ".repeat(120) + "FINAL";
        api.trackerWriteAsk("a", "GL-1", "Task", "GitLab", "gitlab", "closed", target);
        tryVerify(() => !!queue.dialog && queue.dialog.opened && queue.dialog.address === "next");
        verify(queue.dialog.fact.endsWith("FINAL"));
        const send = findChild(queue.dialog, "trackerWriteAskSend");
        const scroll = findChild(queue.dialog, "small-dialog-scroll");
        tryVerify(() => scroll.contentHeight > scroll.height && scroll.height > 0);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => scroll.contentY > 0);
        verify(send.mapToItem(queue.dialog.contentItem, 0, send.height).y <= queue.dialog.height);
        api.revisions.a = "moved";
        send.clicked();
        tryVerify(() => !queue.dialog);
        compare(api.sent.length, 0);
        compare(api.skipped.length, 0);
    }

    function test_keep_is_explicit_and_only_the_chosen_issue_is_sent() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        api.trackerWriteAsk("a", "GL-1", "First", "GitLab", "gitlab", "open", "closed");
        api.trackerPushNeedsConfirm("b", "#2", "Second", "GitHub", "open", "closed");
        api.trackerPushNeedsConfirm("c", "#3", "Third", "GitHub", "open", "closed");
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        findChild(queue.dialog, "trackerWriteAskSend").forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryVerify(() => !!queue.dialog && queue.dialog.opened && queue.dialog.taskId === "b");
        compare(api.sent, [{id:"a",address:"1",outside:false}]);
        keyClick(Qt.Key_Return);
        tryVerify(() => !!queue.dialog && queue.dialog.opened && queue.dialog.taskId === "c");
        compare(api.skipped, ["b"]);
        findChild(queue.dialog, "trackerPushConfirmSend").clicked();
        tryVerify(() => !queue.dialog);
        compare(api.sent.length, 2);
        compare(api.sent[1], {id:"c",address:"3",outside:true});
    }

    function jiraForm() {
        return { issue: "PAY-357", from: "Open", title: "Test", choices: [
            {id:"go", label:"Resolve", status:"Done", fields:[
                {key:"why", kind:"textarea", required:true, label:"Why", options:[]}
            ]},
            {id:"later", label:"Defer", status:"Done", fields:[
                {key:"why", kind:"string", required:false, label:"Reference", options:[]}
            ]}
        ]};
    }

    function test_transition_values_stay_with_their_choice_and_escape_guards_input() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        api.jiraTransitionReady("a", "1", jiraForm());
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        const view = queue.dialog;
        const selector = findChild(view, "jira-workflow-transition");
        const fields = findChild(view, "jira-workflow-fields");
        const discard = findChild(view, "jira-workflow-discard");
        compare(view.canSend, false);
        selector.currentIndex = 0;
        selector.activated(0);
        verify(fields.feedback.includes("Why"));
        fields.put("why", "line 1\nline 2");
        verify(view.canSend);
        selector.currentIndex = 1;
        selector.activated(1);
        compare(view.values.why, undefined);
        fields.put("why", "PAY-144");
        selector.currentIndex = 0;
        selector.activated(0);
        compare(view.values.why, "line 1\nline 2");
        keyClick(Qt.Key_Escape);
        tryCompare(discard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(discard, "visible", false);
        verify(view.opened && view.canSend);
        api.revisions.a = "changed";
        api.mrRevisionChanged();
        verify(view.stale && !view.canSend);
        verify(!!view.error && view.values.why.includes("line 2"));
        view.submit();
        compare(api.sent.length, 0);
        verify(view.dismissTop());
        tryCompare(discard, "opened", true);
        findChild(discard, "jira-workflow-leave").clicked();
        tryVerify(() => !queue.dialog);
    }

    function test_transition_waits_for_the_right_reply_and_keeps_input_after_an_error() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        const form = jiraForm();
        form.choices = form.choices.slice(0, 1);
        api.jiraTransitionReady("a", "1", form);
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        const view = queue.dialog;
        const fields = findChild(view, "jira-workflow-fields");
        fields.put("why", "Reviewed");
        view.submit();
        view.submit();
        compare(api.sent.length, 1);
        verify(view.sending);
        api.jiraTransitionFinished("a", "wrong", "");
        verify(view.sending && view.opened);
        api.jiraTransitionFinished("a", "1", "Server rejected this transition");
        verify(!view.sending && view.opened);
        compare(view.values.why, "Reviewed");
        verify(view.error.includes("rejected"));
        fields.put("why", "Approved");
        view.submit();
        compare(api.sent[1].values.why, "Approved");
        api.jiraTransitionFinished("a", "1", "");
        tryVerify(() => !queue.dialog);
    }

    function test_connection_change_during_submission_preserves_text_until_the_matching_reply() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        const form = jiraForm();
        form.choices = form.choices.slice(0, 1);
        api.jiraTransitionReady("a", "1", form);
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        const view = queue.dialog;
        findChild(view, "jira-workflow-fields").put("why", "Release 3\nWaiting for feedback");
        view.submit();
        verify(view.sending);
        api.revisions.a = "changed";
        api.mrRevisionChanged();
        verify(view.stale && !view.sending && !view.canSend);
        compare(view.error, I18n.t("transition.unknown"));
        const saved = findChild(view, "jira-workflow-unsent");
        verify(saved.visible && saved.text.includes("Waiting for feedback"));
        view.submit();
        compare(api.sent.length, 1);
        api.jiraTransitionFinished("a", "changed", "");
        verify(view.opened && saved.visible);
        api.jiraTransitionFinished("a", "1", "");
        tryVerify(() => !queue.dialog);
    }

    function test_interleaved_replies_do_not_overwrite_an_approval_or_show_a_stale_question() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        api.trackerWriteAsk("a", "GL-1", "First", "GitLab", "gitlab", "open", "closed");
        // Replies arrive on the same frame, before the first popup has entered.
        api.jiraTransitionReady("b", "2", {title:"Stale"});
        api.trackerPushNeedsConfirm("c", "#42", "Outside", "GitHub", "open", "closed");
        api.jiraTransitionReady("d", "4", {title:"Current"});
        api.jiraTransitionReady("d", "4", {title:"Current"});
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        compare(queue.dialog.key, "GL-1");
        verify(queue.dialog.eyebrow.includes("Team A"));
        compare(queue.remaining, 3);
        api.account = "Team B";
        api.revisions.b = "updated";
        keyClick(Qt.Key_Escape);
        tryVerify(() => !!queue.dialog && queue.dialog.opened && queue.dialog.taskId === "c");
        compare(queue.dialog.key, "#42");
        verify(queue.dialog.eyebrow.includes("Team A"));
        verify(queue.dialog.fact.includes("Outside"));
        compare(queue.dialog.title, I18n.t("tracker.notMine.outside").arg("GitHub"));
        compare(queue.remaining, 1);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !!queue.dialog && queue.dialog.opened && queue.dialog.taskId === "d");
        compare(queue.dialog.form.title, "Current");
        compare(findChild(queue.dialog.contentItem, "jira-workflow-source").text, "Team A");
        api.activeProfileId = "personal";
        tryVerify(() => !queue.dialog && queue.remaining === 0);
        compare(api.skipped.length, 0);
    }

    function test_keep_the_others_local_only_applies_to_the_shown_revisions() {
        const queue = createTemporaryObject(queueComponent, host);
        const api = queue.controller;
        api.jiraTransitionReady("a", "1", {title:"Work"});
        api.trackerWriteAsk("b", "GL-1", "Title", "GitLab", "gitlab", "open", "closed");
        api.jiraTransitionReady("c", "3", {title:"Changed"});
        api.jiraTransitionReady("d", "old", {title:"Replaced"});
        tryVerify(() => !!queue.dialog && queue.dialog.opened);
        compare(queue.remaining, 2);
        api.revisions.c = "4";
        const skip = findChild(queue.dialog, "tracker-keep-pending");
        verify(!!skip);
        tryVerify(() => skip.visible && skip.width > 0 && skip.height > 0);
        mouseClick(skip);
        compare(api.skipped, ["b"]);
        compare(queue.remaining, 0);
        compare(queue.dialog.taskId, "a");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !queue.dialog);
    }
}
