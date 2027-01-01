pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Shared destinations for Today, the Git line, Ctrl+K and the open ticket.
QtObject {
    id: root
    readonly property WorkHistory history: WorkHistory { controller: AppController }
    readonly property int revision: root.history.revision
    signal requested(var point)
    // Opening a different card is not a request to attach a note to it.
    // The address is only used to offer a shortcut in Quick Note.
    property var visibleTask: null
    readonly property string branchTask: AppController.focusedRepoState.error
        || !AppController.focusedRepo || !AppController.focusedBranch
        || AppController.focusedBranch === "(detached HEAD)" ? "" : AppController.focusedTaskId
    function suggestedTask() {
        if (root.visibleTask && root.history.valid(root.visibleTask)) {
            const open = root.history.identify("task", root.visibleTask.id);
            return open.archived ? null : open;
        }
        const timer = AppController.runningTimer();
        const active = timer.id && timer.profileId === AppController.activeProfileId ? timer.id : "";
        if (active && root.branchTask && active !== root.branchTask) return null;
        const ref = root.history.identify("task", active || root.branchTask || "");
        return ref.address && !ref.archived && !ref.done ? ref : null;
    }
    function hash(value) { return root.history.fingerprint(String(value || "")); }
    // Persist a position, never a selection. Text imported while the window
    // was closed must not become the target of an unsuspecting keystroke.
    function caret(field) {
        const pos = Math.max(0, Math.min(field.length, field.cursorPosition));
        return { caret:pos, length:field.length, stamp:Qt.md5(field.getText(Math.max(0, pos - 32), Math.min(field.length, pos + 32))) };
    }
    function restoreCaret(field, mark) {
        if (!mark || mark.caret === undefined || field.length !== mark.length || mark.caret > field.length
                || mark.stamp !== Qt.md5(field.getText(Math.max(0, mark.caret - 32), Math.min(field.length, mark.caret + 32)))) return false;
        field.cursorPosition = mark.caret;
        return true;
    }
    function label(ref) {
        if (ref.kind === "quick") return I18n.t("quickNote.title");
        if (ref.kind === "note") return [ref.folder, ref.title || I18n.t("work.untitled")].filter(Boolean).join(" / ");
        return [ref.key || ref.id, ref.title].filter(Boolean).join(" · ");
    }
    function make(ref, action, extra) {
        return Object.assign({ ref:ref, action:action, title:root.label(ref), text:I18n.t("work." + action) }, extra || {});
    }
    function savedStep(items, mark) {
        if (!mark?.step || mark.section !== "steps") return null;
        return items.find(item => !item.done && root.hash(item.id) === mark.step) || null;
    }
    function taskPoint(ref) {
        const pos = ref.position || {};
        if (pos.section === "comments" && ref.hasComment) return root.make(ref, "comment");
        if (pos.section === "notes") return root.make(ref, "personal");
        if (pos.section === "steps") {
            const step = root.savedStep(AppController.taskChecklist(ref.id), pos);
            if (pos.draft && AppController.taskInput(ref.id, "step").value) return root.make(ref, "finishStep");
            if (!step && !AppController.unfinishedSteps(ref.id)) return root.make(ref, "task");
            return root.make(ref, "steps", step ? {step:step, title:[ref.key || ref.id, step.text].join(" · ")} : {});
        }
        if (pos.section === "desc" || pos.section === "body") return root.make(ref, "description");
        return root.make(ref, "task");
    }
    function reviewKey(target) {
        const number = String(target.ref || "");
        const sign = /^\d+$/.test(number) ? (target.provider === "gitlab" ? "!" : "#") : "";
        return String(target.project || "") + sign + number;
    }
    function linkedReviews(links) {
        const rows = [];
        for (const link of links) {
            if (!link.review || !link.exists || link.done || !link.linkId || link.kind !== "related") continue;
            const review = AppController.reviewTarget(link.target);
            if (!review.open || !review.connected || !review.returnAddress || review.multipleLinks ||
                    review.url !== link.url || review.profile !== AppController.activeProfileId) continue;
            rows.push(Object.assign({reviewTarget:review}, link));
        }
        return rows;
    }
    function reviewPoint(ref, draftOnly) {
        const target = AppController.reviewTarget(ref.id);
        const address = root.hash(target.returnAddress);
        if (!target.key || target.profile !== ref.owner) return null;
        if (ref.position?.review && ref.position.review !== address) {
            if (!draftOnly) return null;
            ref = root.history.identify("review", ref.id);
        }
        const pos = ref.position || {};
        const live = !!target.connected && !!target.open && !target.multipleLinks;
        const draftRows = target.draftCount ? AppController.reviewDraftsForTarget(ref.id, target.key) : [];
        const match = row => !row.localKey && !row.summary && root.hash(row.thread) === (pos.discussion || "");
        let saved = pos.draft ? draftRows.find(match) : null;
        if (!saved && draftOnly && draftRows.length === 1) saved = draftRows[0];
        const ticket = root.reviewKey(target);
        const extra = { review:address, reviewKey:ticket, title:[ticket, ref.title].filter(Boolean).join(" · ") || root.label(ref) };
        if ((draftOnly || pos.draft || pos.section === "drafts") && draftRows.length) {
            if (!saved || saved.localKey || saved.summary || !live || target.moved || saved.uncertain
                    || !target.head || saved.head !== target.head) {
                return root.make(ref, "drafts", Object.assign(extra, { discussion:saved && !saved.localKey ? root.hash(saved.thread) : "" }));
            }
            return root.make(ref, "reply", Object.assign(extra, {discussion:root.hash(saved.thread)}));
        }
        if (draftOnly || !live || !address) return null;
        if (pos.section === "ci" && (target.canReadCi || AppController.ciOf(ref.id).state)) return root.make(ref, "ci", extra);
        if (pos.inThread) return root.make(ref, "discussion", Object.assign(extra, {discussion:pos.discussion || ""}));
        return root.make(ref, "review", extra);
    }
    // Keep the issue underneath a review only while the original explicit
    // relation and both accounts still match. Never guess from a branch name.
    function originFor(point) {
        const ref = point?.ref;
        if (ref?.kind !== "review" || !ref.position?.origin || !root.history.valid(ref)) return null;
        for (const link of AppController.taskRelations(ref.id)) {
            if (link.kind !== "related" || !link.exists || link.done || !link.linkId || link.review) continue;
            const host = root.history.identify("task", link.target);
            if (host.address !== ref.position.origin) continue;
            const own = AppController.reviewTarget(host.id);
            if (own.connected && own.open) return null;
            const same = root.linkedReviews(AppController.taskRelations(host.id)).some(row =>
                row.linkId === link.linkId && row.target === ref.id && root.hash(row.reviewTarget.returnAddress) === point.review);
            return same ? host : null;
        }
        return null;
    }
    function point(ref) {
        if (!ref || !ref.address || !root.history.valid(ref)) return null;
        if (ref.kind === "note") return root.make(ref, "note");
        if (ref.kind === "quick") return AppController.quickNoteDraft().text ? root.make(ref, "quick") : null;
        if (ref.kind === "review") return root.reviewPoint(ref, false);
        return root.taskPoint(ref);
    }
    function draftFor(id) {
        const task = root.history.identify("task", id);
        if (!task.address || task.archived) return null;
        if (task.hasReview) {
            const saved = root.history.read("review", id);
            const ref = saved.address ? saved : root.history.identify("review", id);
            const point = root.reviewPoint(ref, true);
            if (point) return point;
        }
        if (!task.hasComment) return null;
        const place = root.history.read("task", id);
        return root.make(place.address ? place : task, "comment");
    }
    function lastTask(id) {
        if (!id) return null;
        const doc = root.history.read("task", id);
        const review = root.history.read("review", id);
        if (review.at && (!doc.at || review.at >= doc.at)) return review;
        return doc.at ? doc : null;
    }
    function forTask(id) {
        if (!id) return null;
        const ref = root.lastTask(id);
        if (ref && (ref.archived || ref.done)) return null;
        const task = root.history.identify("task", id);
        if (!task.address || task.archived || task.done) return null;
        const linked = root.history.reviewFrom(task);
        if (linked.at && (!ref || linked.at > ref.at)) {
            const point = root.point(linked);
            if (point && root.originFor(point)?.address === task.address) return point;
        }
        return root.point(ref) || root.draftFor(id);
    }
    function checkout() {
        if (!root.branchTask) return null;
        const ref = root.history.identify("task", root.branchTask);
        if (!ref.address || ref.archived || ref.done) return null;
        const point = root.forTask(ref.id);
        const pr = AppController.focusedRepoState.pr;
        if (point && (point.ref.kind !== "review" || !pr?.url || AppController.reviewTarget(point.ref.id).url === pr.url))
            return point;
        return root.make(ref, "task");
    }
    function destinations(limit, includeDrafts) {
        const rows = [], used = new Set();
        function add(p) {
            if (!p || rows.length >= limit) return;
            const key = (p.ref.kind === "review" ? "task" : p.ref.kind) + "/" + p.ref.id;
            if (used.has(key)) return;
            used.add(key);
            rows.push(p);
        }
        const recent = root.history.recent(12);
        for (const ref of recent) {
            add(root.point(ref));
            if (rows.length) break;
        }
        if (includeDrafts) {
            add(root.checkout());
            if (rows.length < limit) {
                for (const ref of root.history.draftTasks(limit + 2)) {
                    if (rows.length >= limit) break;
                    add(root.draftFor(ref.id));
                }
                if (rows.length < limit && AppController.quickNoteDraft().text) {
                    const quick = root.history.read("quick", "");
                    add(root.point(quick.address ? quick : root.history.identify("quick", "")));
                }
            }
        }
        for (const ref of recent) {
            if (rows.length >= limit) break;
            add(root.point(ref));
        }
        return rows;
    }
    function preferred(fixedTask) {
        if (fixedTask) return root.forTask(fixedTask);
        return root.checkout() || root.destinations(1, false)[0] || null;
    }
    // OnMe includes an initial review, an @mention and an actual reply.
    // The last author is not necessarily the person who mentioned us.
    function inboxReason(entry, detailed) {
        if (entry.kind === "thread") {
            if (entry.reason === "mention") return I18n.t(detailed ? "work.mentioned" : "inbox.mention");
            if (entry.reason === "replied") {
                if (!detailed) return I18n.t("inbox.reply");
                const who = String(entry.actor || "").trim();
                return who ? I18n.t("work.replyFrom").arg(who) : I18n.t("work.newReply");
            }
        }
        if (entry.kind === "ci") return I18n.t(entry.state === "failed" ? "inbox.failed" : "inbox.passed");
        return I18n.t("inbox." + entry.kind);
    }
    // Derive a small change list from the inbox and the last confirmed facts.
    // Looking at the list never marks anything as read or polls a service.
    function changesFor(id, baseline, visit) {
        if (!id) return [];
        const doc = visit || root.history.read("task", id);
        const review = root.history.read("review", id);
        const latest = review.seenAt && (!doc.seenAt || review.seenAt > doc.seenAt) ? review : doc;
        return root.changes(baseline && baseline.seenAt >= (latest.seenAt || 0) ? baseline : latest);
    }
    // Compare the reviews seen on this card, including a CI result read
    // without opening the review. An unlinked or moved review has no match.
    function taskChanges(id, displayed, previous, taskRef) {
        if (!id) return [];
        const visit = previous || root.history.read("task", id);
        const updates = root.changesFor(id, null, visit);
        if (updates.length >= 3) return updates;
        const task = taskRef || root.history.identify("task", id);
        const last = root.history.reviewFrom(task);
        if (!visit.related && !last.address) return updates;
        const links = displayed || root.linkedReviews(AppController.taskRelations(id));
        const linked = [];
        for (const link of links) {
            const prior = visit.related?.[root.hash(link.linkId)];
            let baseline = null;
            if (prior) {
                const ref = root.history.identify("review", link.target);
                if (!ref.address || ref.address !== prior.address || prior.review !== root.hash(link.reviewTarget.returnAddress)) continue;
                baseline = Object.assign({}, ref, {facts:prior, seenAt:visit.seenAt});
            } else {
                // A direct jump can open a review hidden under “more”.
                if (link.target !== last.id || (visit.seenAt && last.seenAt <= visit.seenAt)) continue;
                const point = root.point(last);
                if (!point || root.originFor(point)?.address !== task.address) continue;
            }
            for (const change of root.changesFor(link.target, baseline)) {
                if (change.kind !== "thread" && change.kind !== "files" && change.kind !== "ci") continue;
                const entry = Object.assign({}, change, {host:task, source:root.reviewKey(link.reviewTarget), linkId:link.linkId});
                if (entry.kind === "ci" && entry.state === "failed") linked.unshift(entry);
                else linked.push(entry);
            }
        }
        return updates.concat(linked).slice(0, 3);
    }
    function changes(ref) {
        const seen = ref && (ref.seenAt || ref.at);
        if (!seen || !ref.facts || !root.history.valid(ref)
                || (ref.kind !== "task" && ref.kind !== "review")) return [];
        const now = root.history.facts(ref);
        const before = ref.facts;
        const same = !!now.review && now.review === before.review;
        const delta = [];
        const keys = new Set();
        const task = root.history.identify("task", ref.id);
        function add(key, label, event) {
            if (keys.has(key) || delta.length >= 3) return;
            keys.add(key);
            delta.push({kind:key, text:label, event:event || null, task:task, address:now.review || "",
                        run:now.run, head:now.head, state:now.ci, status:now.status});
        }
        if (same && now.ci === "failed" && (now.run !== before.run || now.ci !== before.ci))
            add("ci", I18n.t("work.failed"));
        for (const item of AppController.inboxItems) {
            if (item.profile !== ref.owner || item.taskId !== ref.id || item.read || item.closed || item.later
                    || !(new Date(item.at).getTime() > seen)) continue;
            if (same && item.kind === "thread") {
                const target = AppController.reviewTarget(ref.id);
                if (!now.threadSubject || item.provider !== target.provider || root.hash(item.subject) !== now.threadSubject) continue;
                add("thread", root.inboxReason(item, true), item);
            } else if (item.kind === "comments" && now.subject && item.provider === task.provider && root.hash(item.subject) === now.subject)
                add("comments", I18n.t("work.newComments"), item);
            if (delta.length >= 3) break;
        }
        if (same && now.head && before.head && now.head !== before.head) add("files", I18n.t("work.codeChanged"));
        if (same && before.ci && now.ci === "success" && (now.run !== before.run || now.ci !== before.ci))
            add("ci", I18n.t("work.passed"));
        if (before.comments >= 0 && now.comments > before.comments) add("comments", I18n.t("work.newComments"));
        if (now.status && before.status && now.status !== before.status) {
            const status = task.trackerStatus;
            if (status) add("status", I18n.t("work.status").arg(status));
        }
        return delta;
    }
    function changeCurrent(change) {
        if (!change || !change.task || !root.history.valid(change.task)
                || root.history.identify("task", change.task.id).archived) return false;
        if (change.host && (!root.history.valid(change.host) || root.history.identify("task", change.host.id).archived)) return false;
        const fresh = root.history.facts(change.task);
        if (change.kind === "comments") return true;
        if (change.kind === "status") return change.status === fresh.status;
        if (!change.address || change.address !== fresh.review) return false;
        if (change.kind === "ci") return change.run === fresh.run && change.state === fresh.ci;
        return change.kind === "thread" || (change.kind === "files" && change.head === fresh.head);
    }
    function openChange(change) {
        if (!root.changeCurrent(change)) { AppController.showToast(I18n.t("work.changed")); return; }
        root.open(root.make(change.host || change.task, "task", {change:change}));
    }
    function current(point) {
        if (!point || !root.history.valid(point.ref)) return false;
        const ref = point.ref;
        if (root.history.identify(ref.kind, ref.id).archived) return false;
        if (ref.kind === "quick") return !!AppController.quickNoteDraft().text;
        if (ref.kind !== "review") return true;
        const live = AppController.reviewTarget(ref.id);
        if (live.profile !== ref.owner || point.review !== root.hash(live.returnAddress)) return false;
        if (point.action === "drafts") return live.draftCount > 0;
        if (!live.open || !live.connected || live.multipleLinks) return false;
        return point.action !== "ci" || !!live.canReadCi || !!AppController.ciOf(ref.id).state;
    }
    function open(point) {
        if (!root.current(point)) {
            AppController.showToast(I18n.t("work.changed"));
            return;
        }
        root.requested(point);
    }
}
