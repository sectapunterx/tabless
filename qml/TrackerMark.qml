pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import TodoCpp

// One focus stop for an actionable state. Keep the whole line usable when
// the list elides the end of it. Missing upstream can also mean lost access.
Text {
    id: markT

    // The task's id and its `ticket` map (from the model, or taskById()).
    property var api: AppController
    property string taskId: ""
    property var ticket: ({})
    property string trackerName: ""
    property bool writeOn: false
    // "решить": the owner opens its conflict dialog.
    signal resolveRequested()

    readonly property bool isTicket: !!(markT.ticket && markT.ticket.provider)
    // syncState comes from the model; a hand-built task map (the archive,
    // tests, taskById) may only carry the older flags.
    readonly property string syncState: !markT.isTicket ? "synced"
        : (markT.ticket.syncState
           || (markT.ticket.gone ? "gone"
               : markT.ticket.unsynced ? (markT.ticket.queued ? "queued" : "error") : "synced"))
    // A move left over while the tracker's switch is off: it only goes out
    // when the user sends it (APP-243).
    readonly property bool unsent: !markT.writeOn && (syncState === "queued" || syncState === "error")
    readonly property bool gone: markT.isTicket && (syncState === "gone" || !!markT.ticket.gone)
    readonly property bool conflict: markT.isTicket && !!markT.ticket.conflict && !gone
    readonly property bool outOfScope: markT.isTicket && !!markT.ticket.outOfScope && !gone
    readonly property bool pending: markT.isTicket && !gone
        && (syncState === "pushing" || syncState === "queued" || syncState === "error")
    readonly property string tracker: markT.trackerName || (markT.isTicket ? markT.ticket.provider : "")
    readonly property string statusAction: markT.pending && !markT.conflict && markT.syncState !== "pushing"
        ? IntegrationActivity.statusAction(markT.api, markT.taskId, markT.ticket, markT.writeOn) : ""
    readonly property string action: !markT.taskId || !markT.isTicket ? ""
        : markT.gone ? "missing" : markT.conflict ? "resolve"
        : markT.statusAction === "retry" ? "retry" : markT.statusAction ? "settings" : ""
    readonly property string words: {
        if (!markT.isTicket) return "";
        if (markT.gone) return I18n.t("taskcard.mark.gone").arg(markT.tracker) + " · " + I18n.t("taskcard.mark.choose");
        const parts = [];
        if (markT.conflict)
            parts.push(I18n.t("taskcard.mark.conflict").arg(markT.tracker) + " · " + I18n.t("taskcard.mark.resolve"));
        if (markT.pending) {
            if (markT.syncState === "pushing") parts.push(I18n.t("taskcard.pushing"));
            else if (markT.unsent || markT.action === "settings") parts.push(I18n.t("taskcard.mark.unsent"));
            else if (markT.syncState === "queued") parts.push(I18n.t("taskcard.mark.waiting"));
            else parts.push(I18n.t("taskcard.mark.refused") + (markT.action === "retry" ? " · " + I18n.t("taskcard.mark.retry") : ""));
        }
        if (markT.outOfScope) parts.push(I18n.t("taskcard.mark.outOfScope").arg(markT.tracker));
        return parts.join(" · ");
    }
    readonly property string tip: {
        if (gone) return I18n.t("taskcard.gone.tip");
        if (conflict) return I18n.t("taskcard.conflict.tip");
        if (syncState === "pushing") return I18n.t("taskcard.pushing.tip");
        if (pending) {
            const hint = !statusAction ? I18n.t("ticket.localColumn")
                : action === "settings" && !statusAction.startsWith("int-write-") ? IntegrationActivity.connectionReason(statusAction, markT.tracker)
                : unsent ? I18n.t("taskcard.unsent.tip")
                : I18n.t(syncState === "queued" ? "taskcard.queued.tip" : "taskcard.unsynced.tip");
            return hint + (markT.ticket.syncError ? "\n" + I18n.t("taskcard.syncError").arg(markT.ticket.syncError) : "");
        }
        return outOfScope ? I18n.t("taskcard.outOfScope.tip") + (markT.writeOn ? " " + I18n.t("taskcard.outOfScope.noSync") : "") : "";
    }
    function current() {
        if (!markT.taskId || !markT.visible || !markT.action) return null;
        const task = markT.api.taskById(markT.taskId);
        const live = task.ticket || {};
        if (task.id !== markT.taskId
            || ["provider","key","url","project","review"].some(k => live[k] !== markT.ticket[k])
            || (live.details || {}).kind !== (markT.ticket.details || {}).kind) return null;
        if (markT.action === "missing") return live.gone ? task : null;
        if (live.gone) return null;
        if (markT.action === "resolve") return live.conflict ? task : null;
        return !live.conflict && live.unsynced && !live.review ? task : null;
    }
    function stamp(task) {
        if (!task) return "";
        const origin = markT.api.taskInput(task.id, "comment");
        return JSON.stringify([markT.api.activeProfileId, task.id, origin.address, origin.kind,
            origin.owner, task.title, task.archived, markT.action]);
    }
    function activate() {
        const task = markT.current();
        if (!task) return;
        if (markT.action === "resolve") markT.resolveRequested();
        else if (markT.action === "missing") {
            if (markT.review) return;
            markT.review = decision.createObject(markT, {snapshot: task, origin: markT.stamp(task)});
            markT.review.open();
        } else IntegrationActivity.runStatusAction(markT.api, task.id, task.ticket, markT.writeOn, markT.statusAction);
    }
    property var review: null
    onTaskIdChanged: if (review) review.close()
    onVisibleChanged: if (!visible && review) review.close()
    onTicketChanged: if (review && review.origin !== markT.stamp(markT.current())) review.close()
    Component {
        id: decision
        SmallDialog {
            id: missing
            objectName: "tracker-mark-choice"
            required property var snapshot
            required property string origin
            preferredWidth: Theme.px(584)
            eyebrow: [snapshot.ticket.key, snapshot.ticket.url].filter(Boolean).join(" · ")
            title: I18n.t("taskcard.mark.question").arg(markT.tracker)
            fact: snapshot.title + "\n\n" + I18n.t("taskcard.gone.tip") + "\n\n" + I18n.t("taskcard.mark.options")
            factColor: Theme.text
            onOpened: back.forceActiveFocus(Qt.TabFocusReason)
            onAccepted: missing.close()
            onClosed: {
                markT.review = null;
                missing.destroy();
            }
            Connections {
                target: markT.api
                function onActiveProfileChanged() { missing.close(); }
            }
            function choose(local) {
                if (!missing.opened) return;
                const task = markT.current();
                const ok = markT.action === "missing" && missing.origin === markT.stamp(task);
                missing.close();
                if (!ok) return;
                if (local) markT.api.keepGoneTicketLocally(task.id);
                else if (!task.archived) markT.api.setArchived(task.id, true);
            }
            buttons: [
                PillButton { id: back; text: I18n.t("common.cancel"); onClicked: missing.close() },
                PillButton {
                    objectName: "tracker-mark-archive"
                    visible: !missing.snapshot.archived
                    text: I18n.t("taskcard.mark.remove")
                    onClicked: missing.choose(false)
                },
                PillButton {
                    objectName: "tracker-mark-keep"
                    text: I18n.t("taskcard.mark.keep")
                    actionHint: I18n.t("taskcard.mark.unlinkHint")
                    onClicked: missing.choose(true)
                }
            ]
        }
    }

    visible: words.length > 0
    text: words
    textFormat: Text.PlainText
    color: action ? Theme.link : Theme.textMuted
    font.family: Theme.fontUi
    font.pixelSize: Theme.fsXs
    font.underline: !!action && (markHover.hovered || actionArea.activeFocus)
    Loader {
        id: actionArea
        anchors.fill: parent
        active: !!markT.action && markT.visible
        sourceComponent: ClickArea {
            objectName: "tracker-mark-action"
            label: [markT.ticket.key, markT.words,
                    markT.statusAction ? IntegrationActivity.statusActionLabel(markT.statusAction) : ""].filter(Boolean).join(" · ")
            tip: [markT.truncated ? markT.words : "", markT.tip].filter(Boolean).join("\n")
            onActivated: markT.activate()
        }
    }
    HoverHandler { id: markHover }
    QQC.ToolTip.visible: !markT.action && markHover.hovered && markT.tip.length > 0
    QQC.ToolTip.delay: 600
    QQC.ToolTip.text: markT.tip
}
