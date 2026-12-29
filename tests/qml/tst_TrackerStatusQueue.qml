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
                property string account: "Team A"
                function taskTrackerConnection(id) { return { label: account }; }
                function trackerStatusKey(id) { return revisions[id] || ""; }
                function discardTrackerPush(id) { skipped = skipped.concat([id]); }
                signal trackerWriteAsk(string id, string key, string title, string name, string providerId, string from, string to)
                signal jiraTransitionReady(string id, string address, var form)
                signal trackerPushNeedsConfirm(string id, string key, string title, string name, string from, string to)
            }
        }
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
