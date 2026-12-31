pragma Singleton
import QtQuick
import TodoCpp
import "TaskFormDraft.js" as Form

// What each integration card's actions are doing, by integration id (design
// audit DES-5): which requests are waiting on the provider, the last error it
// answered with, and when the last sync came back. "Sync now" and "Test
// connection" used to stay clickable while the request ran, and a failure
// lived only in a toast that was gone in three seconds.
//
// A singleton, not state on the Settings view: the view and its cards are
// rebuilt whenever the user moves around, and an answer that arrives in
// between should still be on the same connection's card afterwards.
// Background pulls have a separate controller-owned health record.
QtObject {
    id: activity

    // A personal column and a remote workflow state are separate. One policy
    // feeds the document, context menu, list and board, also for MR/PR cards.
    readonly property var _statusProviders: AppController.trackerWriteProviders
    readonly property var calendarSources: AppController.calendarSubscriptions
    readonly property var _movableReviews: {
        const sources = AppController.appSettings.integrations || {};
        return Object.keys(sources).filter(id => !!sources[id].reviewMovable);
    }
    function inWorkspace(source: var): bool {
        return !!source && !source.elsewhere && source.enabled !== false
            && (!source.profileId || source.profileId === AppController.activeProfileId);
    }
    function canPublishStatus(ticket: var) : bool {
        return !!ticket && !!ticket.provider && !ticket.review && activity._statusProviders.includes(ticket.provider);
    }
    // Completing a task changes its column first. No command here resolves a
    // remote issue, approves a review or publishes a status automatically.
    function completionKey(tracked: bool, done: bool, compact: bool): string {
        if (tracked) return done ? "taskdoc.reopenHere" : "taskdoc.completeHere";
        if (done) return "taskdoc.reopen";
        return compact ? "taskmenu.done" : "taskdoc.complete";
    }
    // Board and document expose a ticket, rows its provider and selection
    // summaries a count. Only an independent reminder changes this action.
    function taskCompletionKey(task: var, done: bool, compact: bool): string {
        if (task?.reminder && !done) return "notify.action.completeReminder";
        const tracked = !!(task?.ticket?.provider || task?.externalProvider || task?.provider || task?.tracked);
        return activity.completionKey(tracked, done, compact);
    }
    function completionFor(ids: var, compact: bool): string {
        if (!ids || ids.length === 0) return "";
        // Calendar/Today rows are projections and need not contain the issue.
        // Look up just the status and the source, without fetching a document.
        const s = AppController.estimateSummary(ids);
        return I18n.t(activity.taskCompletionKey(s, !!s.count && s.count === s.done, compact));
    }
    function columnLock(ticket: var) : string {
        if (!ticket || !ticket.provider) return "";
        if (ticket.review) return activity._movableReviews.includes(ticket.provider) ? "" : I18n.t("ticket.lockReview");
        if (!activity.canPublishStatus(ticket)) return "";
        if (ticket.gone) return I18n.t("taskcard.gone.tip");
        if (ticket.outOfScope) return I18n.t("ticket.lockOutside");
        return "";
    }
    function columnHint(ticket: var) : string {
        if (!ticket || !ticket.provider) return "";
        const status = ticket.remoteStatus ? I18n.t("taskcard.trackerStatus").arg(ticket.remoteStatus) + "\n" : "";
        return status + (activity.columnLock(ticket)
                || I18n.t(activity.canPublishStatus(ticket) ? "ticket.publishAfterReview" : "ticket.localColumn"));
    }
    // Only an actual pause record is evidence of a failed request. A
    // missing grant or a local copy says nothing about network health.
    function postingPause(api: var, provider: string, review: bool): var {
        const pauses = api?.pausedFeatures || [];
        return pauses.find(p => p.id === "edit:" + provider)
            || pauses.find(p => p.id === "sync:" + provider)
            || (review && pauses.find(p => p.id === "mrThreads")) || null;
    }
    function postingPauseText(p: var, name: string): string {
        if (p.kind === "noAccess" && p.status > 0) return I18n.t("posting.denied").arg(name).arg(p.status);
        if (p.status > 0) return I18n.t("posting.error").arg(name).arg(p.status);
        if (p.status < 0) return I18n.t("posting.command");
        return I18n.t("posting.noResponse").arg(name);
    }

    // There is no useful permission switch until this account is active.
    function connectionRow(api: var, provider: string, inactive: bool): string {
        const cfg = ((api.appSettings || {}).integrations || {})[provider] || {};
        if (inactive) return "int-connection-" + provider;
        if (cfg.connected === false) return "int-card-" + provider;
        if ((api.disabledTrackers || []).includes(provider)) return "int-enable-" + provider;
        if (cfg.profileId && cfg.profileId !== api.activeProfileId) return "int-profile-" + provider;
        return "";
    }
    function statusAction(api: var, id: string, ticket: var, writing: bool): string {
        if (!api || !id || !ticket || !ticket.unsynced || ticket.review || ticket.gone || ticket.conflict
            || ticket.syncState === "pushing" || !ticket.provider || !AppController.trackerCanWriteStatus(ticket.provider)) return "";
        return activity.connectionRow(api, ticket.provider, api.taskTrackerConnection(id).active === false)
            || (writing ? "retry" : "int-write-status-" + ticket.provider);
    }
    function statusActionLabel(action: string): string {
        if (action === "retry") return I18n.t("taskcard.sendPush");
        if (action.startsWith("int-write-")) return I18n.t("taskcard.statusAccess");
        if (action.startsWith("int-connection-")) return I18n.t("trackerAccount.select");
        return I18n.t("trackerAccount.label");
    }
    function runStatusAction(api: var, id: string, ticket: var, writing: bool, shown: string) {
        if (!shown || shown !== activity.statusAction(api, id, ticket, writing)) return;
        // Retry checks the current status first and still needs approval.
        if (shown === "retry") api.retryTrackerPush(id);
        else api.trackerSettingsRequested(ticket.provider, shown);
    }
    // A toast can outlive the account, the attempted move and its permission.
    function failedMoveActions(api: var, id: string): var {
        const address = api.trackerStatusKey(id);
        const ticket = api.taskById(id).ticket;
        if (!address || !ticket || !ticket.provider) return [];
        const action = activity.statusAction(api, id, ticket, api.trackerWriteEnabled(ticket.provider));
        if (!action) return [];
        return [{label: action === "retry" ? I18n.t("sync.retry") : activity.statusActionLabel(action), fn: () => {
            if (address !== api.trackerStatusKey(id)) return;
            const live = api.taskById(id).ticket;
            if (live && live.provider)
                activity.runStatusAction(api, id, live, api.trackerWriteEnabled(live.provider), action);
        }}];
    }
    function readOnlyMoveActions(api: var, id: string, url: string): var {
        // Review cards have no trackerStatusKey. Use their document address.
        const origin = Form.context(api, id, "move");
        if (!origin) return [];
        const current = () => {
            if (!Form.current(api, origin)) return false;
            const task = api.taskById(id);
            return !task.archived && !!task.ticket && String(task.ticket.url || "") === url && !!activity.columnLock(task.ticket);
        };
        if (!current()) return [];
        const actions = [];
        if (url) actions.push({label: I18n.t("tracker.readOnly.open"), fn: () => {
            if (current()) api.openExternalLink(url);
        }});
        actions.push({label: I18n.t("tracker.readOnly.archive"), fn: () => {
            if (current()) api.setArchived(id, true);
        }});
        return actions;
    }

    // id -> { busy: { sync|test|oauth|signin: started ms }, error, errorAt, syncedAt }
    property var states: ({})
    // Busy and failure text belongs to this provider connection only. Do not
    // retain credentials or copy the integration's free-form fields here.
    function scope(key: string): string {
        const cfg = (AppController.appSettings.integrations || {})[key] || {};
        return JSON.stringify([AppController.activeProfileId, key, cfg.profileId || "", cfg.connectionId || "primary"]);
    }
    function retireOthers() {
        for (const id of Object.keys(activity.states)) {
            if (activity.states[id].scope !== activity.scope(id)) activity.clear(id);
        }
    }

    // Longest a button stays busy with no answer. The browser sign-in has its
    // own timeouts (3 min, 14 for a device code) that do answer; this is only
    // a backstop so a lost reply can't leave a card stuck.
    readonly property var busyLimitMs: ({ sync: 120000, test: 120000, signin: 120000, oauth: 900000 })

    readonly property bool anyBusy: {
        const keys = Object.keys(activity.states)
        for (let i = 0; i < keys.length; ++i)
            if (Object.keys(activity.states[keys[i]].busy || {}).length > 0) return true
        return false
    }

    function patch(key, fields) {
        const m = Object.assign({}, activity.states)
        m[key] = Object.assign({}, m[key] || {}, fields, {scope: activity.scope(key)})
        activity.states = m
    }
    // Call before the request: some answers arrive synchronously.
    function start(key: string, action: string) {
        const busy = Object.assign({}, (activity.states[key] || {}).busy || {})
        busy[action] = Date.now()
        activity.patch(key, { busy: busy })
    }
    function finish(key: string, action: string, ok: bool, message: string) {
        const busy = Object.assign({}, (activity.states[key] || {}).busy || {})
        delete busy[action]
        const fields = { busy: busy }
        if (ok) {
            // A successful connection check cannot clear a failed sync.
            if (action === "sync" || (activity.states[key] || {}).failedAction !== "sync") {
                fields.error = ""
                fields.failedAction = ""
            }
            if (action === "sync") fields.syncedAt = new Date()
        } else if (message.length > 0) {
            fields.error = message
            fields.failedAction = action
            fields.errorAt = new Date()
        }
        activity.patch(key, fields)
    }
    // A deliberate disconnect starts the card over.
    function clear(key: string) {
        const m = Object.assign({}, activity.states)
        delete m[key]
        activity.states = m
    }
    // Frees whatever has been busy longer than its limit. Not an answer, so
    // it leaves no error behind.
    function expire(now: double) {
        const keys = Object.keys(activity.states)
        for (let i = 0; i < keys.length; ++i) {
            const busy = activity.states[keys[i]].busy || {}
            const acts = Object.keys(busy)
            for (let j = 0; j < acts.length; ++j) {
                if (now - busy[acts[j]] > (activity.busyLimitMs[acts[j]] || 120000))
                    activity.finish(keys[i], acts[j], false, "")
            }
        }
    }

    property Connections _results: Connections {
        target: AppController
        function onActiveProfileChanged() { activity.states = ({}); }
        function onAppSettingsJsonChanged() { activity.retireOthers(); }
        function onIntegrationActionFinished(provider, action, ok, message) {
            // The controller's health record covers background pulls. This
            // signal has no owner id, so never attach an unsolicited result
            // to a card that was opened after changing the account.
            const state = activity.states[provider];
            if (state && state.scope === activity.scope(provider) && (state.busy || {})[action])
                activity.finish(provider, action, ok, message);
        }
    }
    property Timer _backstop: Timer {
        interval: 5000
        repeat: true
        running: activity.anyBusy
        onTriggered: activity.expire(Date.now())
    }
}
