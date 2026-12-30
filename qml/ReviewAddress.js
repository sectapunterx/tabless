.pragma library

// A number alone is local to a project. Never show credentials, query
// parameters or the tail of a link to a particular comment as a source.
function host(row) {
    const m = String(row && (row.url || row.prUrl) || "").match(/^https?:\/\/(?:[^/?#]*@)?([^/?#]+)/i);
    return m ? m[1] : "";
}

function project(row) {
    if (!row) return "";
    if (row.project) return row.project;
    const url = String(row.url || row.prUrl || "");
    const path = url.match(/^https?:\/\/[^/?#]+\/([^?#]+?)(?:\/-\/merge_requests|\/pull)\/\d+(?:[/?#]|$)/i);
    return path ? path[1] : "";
}

function fullSource(row) {
    return [project(row), host(row)].filter(Boolean).join(" · ");
}

function select(controller, row) {
    return !!row.taskId && (!row.profileId || row.profileId === controller.activeProfileId)
        && (!row.scope || controller.selectWaitReview(row.taskId, row.profileId, row.scope, row.url));
}

// Both queues open the same native review, including the chosen fold on
// Jira. A stale selection must never open the current task's other review.
function open(controller, row, owner, component, thread, preferTask) {
    if (row.profileId && row.profileId !== controller.activeProfileId) return false;
    if (row.taskId) {
        if (!select(controller, row)) return false;
        const target = controller.reviewTarget(row.taskId);
        if (target.url === row.url && ((target.connected && target.open) || target.draftCount)) {
            if (!owner.viewer) owner.viewer = component.createObject(owner);
            if (!owner.viewer) return false;
            owner.viewer.start(row.taskId, thread ? thread.id : "", false, row.state === "replied");
            return owner.viewer.visible;
        }
        if (preferTask) {
            owner.taskRequested(row.taskId);
            return true;
        }
    }
    const link = String(thread ? thread.url : row.openUrl || row.url || "");
    if (preferTask && !/^https:\/\/[^/?#\s]+/i.test(link)) return false;
    return controller.openMrThread(link);
}
