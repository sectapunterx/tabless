.pragma library

// A credential-bearing URL pasted into a field must not enter settings.
// Such a line remains available only in the current process.
var volatileFields = new Map();

// Local, unfinished fields use the same per-profile store as the capture
// window. A title can be edited. The task id, tracker address and account
// identify the source. Never store the tracker URL or credentials as a key.
function context(controller, id, field, part) {
    if (!id || !controller.activeProfileId) return null;
    const ref = controller.taskInput(id, "step");
    if (!ref || ref.taskId !== id || !ref.address) return null;
    const address = JSON.stringify([controller.activeProfileId, id, ref.address, ref.owner, ref.kind, part || ""]);
    return { profile: controller.activeProfileId, task: id, field: field, part: part || "",
             key: "ticket/" + field + "/" + Qt.md5(address) };
}

function current(controller, form) {
    if (!form || controller.activeProfileId !== form.profile) return false;
    const now = context(controller, form.task, form.field, form.part);
    return !!now && now.key === form.key;
}

function snapshot(controller, form) {
    if (!current(controller, form)) return {};
    return volatileFields.get(form.key) || controller.captureDraftFor(form.profile, form.key);
}

function read(controller, form) {
    return String(snapshot(controller, form).text || "");
}

// Persist on blur, an explicit close or an idle pause, never during IME
// composition. Only the unfinished line belongs here, never a service
// response, access grant, request or a remote checklist.
function store(controller, form, value, origin) {
    if (!form) return false;
    const text = String(value || "");
    if (controller.activeProfileId === form.profile && !current(controller, form)
        && !controller.taskById(form.task).id) {
        clear(controller, form);
        return false;
    }
    if (!text.trim()) return clear(controller, form);
    const data = origin ? {text: text, origin: origin} : {text: text};
    if (/:\/\/[^\s/?#]+@|[?&#](?:access_token|token|key|api[_-]?key|password|signature|x-amz-signature)=|\b(?:bearer\s+|(?:authorization|password|(?:private[-_])?token|secret)\s*[:=])|\b(?:glpat-|gh[pousr]_|github_pat_)/i.test(text)) {
        volatileFields.set(form.key, data);
        controller.saveCaptureDraft(form.profile, {}, form.key);
        return true;
    }
    volatileFields.delete(form.key);
    return controller.saveCaptureDraft(form.profile, data, form.key);
}

function clear(controller, form, expected) {
    if (!form) return false;
    if (expected !== undefined && volatileFields.has(form.key)) {
        if (volatileFields.get(form.key).text !== expected) return false;
        volatileFields.delete(form.key);
        return true;
    }
    volatileFields.delete(form.key);
    return controller.saveCaptureDraft(form.profile, {}, form.key, expected || "");
}
