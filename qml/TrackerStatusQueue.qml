pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Tracker replies can arrive in any order, including during a popup transition.
// Hold a separate approval for every address, never send a batch implicitly.
Item {
    id: queue
    property var controller: AppController
    property var pending: []
    property var current: null
    readonly property var dialog: host.item
    readonly property int remaining: pending.length

    function enqueue(kind: string, id: string, fields: var, expected: string) : void {
        const address = controller.trackerStatusKey(id);
        if (!address || (expected && address !== expected)) return;
        if (current && current.address === address && current.kind === kind) return;
        // A later move of the same ticket supersedes a queued choice.
        // The same server and issue URL can appear in two connections.
        // Show the account whose answer arrived, even when the queue is busy.
        const account = String(controller.taskTrackerConnection(id).label || "");
        const entry = { kind, id, fields, address, account, owner: controller.activeProfileId };
        pending = pending.filter(item => item.id !== id).concat([entry]);
        if (!current) next();
        else checkCurrent();
    }

    function valid(entry: var) : bool {
        return entry.owner === controller.activeProfileId && entry.address === controller.trackerStatusKey(entry.id);
    }

    function checkCurrent() : void {
        if (!current || !dialog || valid(current)) return;
        // A form can contain text the user still needs. Leave it available
        // for inspection, with submission disabled, until it is dismissed.
        if (current.kind === "jira") (dialog as JiraTransitionDialog).invalidate();
        else dialog.close();
    }

    function next() : void {
        if (current || host.active) return;
        const index = pending.findIndex(item => valid(item));
        if (index < 0) {
            pending = [];
            return;
        }
        current = pending[index];
        pending = pending.slice(index + 1);
        host.sourceComponent = current.kind === "jira" ? workflow
                : current.kind === "outside" ? outside : status;
        host.active = true;
    }

    function advance() : void {
        host.active = false;
        current = null;
        next();
    }

    function keepRest() : void {
        const saved = pending;
        pending = [];
        for (const entry of saved) {
            if (valid(entry)) controller.discardTrackerPush(entry.id);
        }
    }

    Connections {
        target: queue.controller
        function onActiveProfileChanged() {
            queue.pending = [];
            if (queue.dialog) queue.dialog.close();
        }
        function onMrRevisionChanged() {
            if (queue.pending.length) queue.pending = queue.pending.filter(entry => queue.valid(entry));
            queue.checkCurrent();
        }
        function onTrackerWriteAsk(taskId: string, key: string, title: string, tracker: string,
                                   providerId: string, from: string, to: string) {
            queue.enqueue("status", taskId, { key, title, tracker, from, to }, "");
        }
        function onJiraTransitionReady(taskId: string, address: string, form: var) {
            queue.enqueue("jira", taskId, form, address);
        }
        function onTrackerPushNeedsConfirm(taskId: string, key: string, title: string,
                                           tracker: string, remoteStatus: string, target: string) {
            queue.enqueue("outside", taskId, { key, title, tracker, remoteStatus, target }, "");
        }
    }
    Loader {
        id: host
        active: false
        onLoaded: {
            const entry = queue.current;
            if (!entry || !queue.valid(entry)) {
                Qt.callLater(queue.advance);
                return;
            }
            const f = entry.fields;
            if (entry.kind === "jira")
                (host.item as JiraTransitionDialog).ask(entry.id, entry.address, f);
            else if (entry.kind === "outside")
                (host.item as TrackerPushConfirmDialog).ask(entry.id, f.key, f.title, f.tracker, f.remoteStatus, f.target);
            else
                (host.item as TrackerWriteAskDialog).ask(entry.id, f.key, f.title, f.tracker, f.from, f.to);
        }
    }

    component Remaining: PillButton {
        objectName: "tracker-keep-pending"
        visible: queue.remaining > 0
        Layout.alignment: Qt.AlignLeft
        small: true
        actionHint: I18n.t("ticket.keepPendingHint")
        text: I18n.t("ticket.keepPending").arg(queue.remaining)
        onClicked: queue.keepRest()
    }
    Component {
        id: status
        TrackerWriteAskDialog {
            controller: queue.controller
            account: queue.current ? queue.current.account : ""
            onClosed: Qt.callLater(queue.advance)
            Remaining {}
        }
    }
    Component {
        id: outside
        TrackerPushConfirmDialog {
            controller: queue.controller
            account: queue.current ? queue.current.account : ""
            onClosed: Qt.callLater(queue.advance)
            Remaining {}
        }
    }
    Component {
        id: workflow
        JiraTransitionDialog {
            controller: queue.controller
            account: queue.current ? queue.current.account : ""
            onClosed: Qt.callLater(queue.advance)
            batchVisible: queue.remaining > 0
            batchActions: [ Remaining { enabled: !(queue.dialog && queue.dialog.sending) } ]
        }
    }
}
