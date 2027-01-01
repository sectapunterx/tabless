// CI of a merge / pull request in the task document (APP-318): hidden for a
// task with no pipeline; the jobs and the log arrive by signal and are kept
// only while the panel shows that task.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskCiPanel"
    when: windowShown
    visible: true
    width: 900
    height: 600

    Item { id: host; anchors.fill: parent }

    SignalSpy { id: settings; target: AppController; signalName: "trackerSettingsRequested" }

    function test_ci_access_prescribes_only_a_relevant_action() {
        const api = {activeProfileId:"work", appSettings:{integrations:{github:{connected:true, profileId:"work", ciFacts:false}}}};
        const target = {key:"a", provider:"github", connected:true, head:"sha", open:true};
        const read = () => IntegrationActivity.ciAccess(api, target, {}, true);
        const copy = IntegrationActivity.ciAccess(api, target, {active:false, missing:true}, true);
        compare(copy.text, I18n.t("ci.copy").arg("GitHub"));
        verify(!copy.row);
        compare(read().row, "int-ci-github");
        api.disabledTrackers = ["github"];
        compare(read().row, "int-enable-github");
        api.disabledTrackers = [];
        api.pausedFeatures = [{id:"ci:github",kind:"noAccess",status:403}];
        compare(read().text, I18n.t("posting.denied").arg("GitHub").arg(403));
        compare(read().row, "int-card-github");
        api.pausedFeatures = [];
        api.appSettings.integrations.github.ciFacts = true;
        target.canReadCi = true;
        compare(read().row, "int-write-ci-github");
        verify(!IntegrationActivity.ciAccess(api, target, {}, false).row);
        for (const prop of ["canRetry", "retryNeedsRead", "moved"]) {
            target[prop] = true;
            verify(!read().row);
            target[prop] = false;
        }
        target.open = false;
        verify(!read().row);
    }

    function test_draft_without_a_connection_opens_the_right_tracker_before_permissions() {
        const view = createTemporaryQmlObject('import TodoCpp; TaskCommentDraft { width: 440; providerId: "gitlab"; taskId: "unknown" }', host);
        view._open = true;
        const button = findChild(view, "task-doc-draft-settings");
        tryCompare(button, "visible", true);
        compare(findChild(view, "task-doc-draft-copy").visible, false);
        settings.clear();
        button.clicked();
        compare(settings.count, 1);
        compare(settings.signalArguments[0][0], "gitlab");
        compare(settings.signalArguments[0][1], "int-card-gitlab");
    }

    function test_ticket_keyboard_command_stops_at_confirmation_and_preserves_the_body() {
        const view = createTemporaryQmlObject("import TodoCpp; TicketDialog {}", host);
        view.source = {write: true, key: "offline"};
        view.creating = true;
        view.form = {stamp: "form", fields: []};
        const title = findChild(view, "ticket-title");
        const body = findChild(view, "ticket-body");
        const confirm = findChild(view, "ticket-confirm");
        title.text = "Sample";
        body.text = "one\ntwo";
        view.open();
        tryCompare(view, "opened", true);
        body.forceActiveFocus();
        body.cursorPosition = 4;
        keyClick(Qt.Key_Down);
        compare(body.cursorPosition, body.length);
        keyClick(Qt.Key_Return);
        compare(body.text, "one\ntwo\n");
        verify(!confirm.visible);
        verify(view.ready);
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryCompare(confirm, "opened", true);
        compare(view.submitted.body, "one\ntwo\n");
        compare(view.action, "");
        keyClick(Qt.Key_Escape);
        tryCompare(confirm, "visible", false);
        compare(body.text, "one\ntwo\n");
        verify(view.visible && !view.busy);
        view.close();
    }

    function test_ticket_and_review_confirm_the_full_plain_text_with_actions_in_view() {
        const body = "first line\n" + "stack <tag> & code\n".repeat(90) + "LAST LINE";
        for (const kind of ["review", "ticket"]) {
            const view = createTemporaryQmlObject("import TodoCpp; " +
                (kind === "review" ? "ReviewDialog" : "TicketDialog") + " {}", host);
            view.open();
            tryCompare(view, "opened", true);
            if (kind === "review") view.pending = { action: "comment", head: "abc", body: body };
            else view.submitted = { title: "Test", body: body };
            const confirm = findChild(view, kind + "-confirm");
            verify(!!confirm);
            confirm.open();
            tryCompare(confirm, "opened", true);
            const scroll = findChild(confirm, "small-dialog-scroll");
            const text = findChild(confirm, "small-dialog-fact");
            const send = findChild(confirm, kind + "-confirm-send");
            verify(text.readOnly && text.selectByMouse && text.text.includes(body));
            tryVerify(() => scroll.height > 0 && scroll.contentHeight > scroll.height);
            const y = send.mapToItem(confirm.contentItem, 0, send.height).y;
            verify(y > 0 && y <= confirm.height && confirm.height <= host.height);
            keyClick(Qt.Key_PageDown);
            tryVerify(() => scroll.contentY > 0);
            compare(send.mapToItem(confirm.contentItem, 0, send.height).y, y);
            keyClick(Qt.Key_Escape);
            tryCompare(confirm, "visible", false);
            verify(view.visible);
            view.close();
            tryCompare(view, "visible", false);
        }
    }

    function test_offline_review_drafts_keep_the_removed_line_and_cancel_deletion_first() {
        const view = createTemporaryQmlObject("import TodoCpp; ReviewDialog {}", host);
        const row = {thread:'line:["old/path.cpp","LEFT",37]', head:"old-sha", path:"old/path.cpp",
                     side:"LEFT", line:37, body:"The rebase removed this line.\n<example>"};
        view.localOnly = true;
        view.draftsOpen = true;
        view.draftRows = [row];
        view.open();
        tryCompare(view, "opened", true);
        const choices = findChild(view, "review-drafts-list");
        const preview = findChild(view, "review-draft-preview");
        const remove = findChild(view, "review-draft-delete");
        const prompt = findChild(view, "review-discard-draft");
        tryCompare(choices, "count", 1);
        choices.currentIndex = 0;
        verify(choices.currentText.includes("old/path.cpp:37"));
        compare(preview.text, row.body);
        verify(preview.readOnly);
        verify(!view.canSend && !view.canReuse && !view.original);
        remove.clicked();
        tryCompare(prompt, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(prompt, "visible", false);
        verify(view.visible && view.draftsOpen);
        compare(preview.text, row.body);
        choices.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        tryCompare(view, "visible", false);
        compare(view.draftRows.length, 0);
    }

    function test_ci_tab_preserves_the_line_and_draft_without_a_write() {
        const view = createTemporaryQmlObject('import TodoCpp; ReviewDialog {}', host);
        verify(!!view);
        view.version = { head: "abc", files: [{path:"src/app.cpp",patch:"@@ -1 +1 @@\n-old\n+new"}] };
        view.selection = { path: "src/app.cpp", side: "RIGHT", line: 1 };
        view.threadId = "line-draft";
        const draft = findChild(view.contentItem,"review-draft");
        verify(!!draft);
        draft.text = "Please cover this case";
        view.showSection("ci");
        compare(view.ciOpen, true);
        compare(view.canSend, false);
        view.showSection("files");
        compare(view.ciOpen, false);
        compare(view.threadId, "line-draft");
        compare(view.selection.path, "src/app.cpp");
        compare(view.selection.line, 1);
        compare(draft.text, "Please cover this case");
    }

    function test_fresh_run_replaces_log_even_on_same_task_and_same_outcome() {
        const previous = AppController.activeProfileId;
        const profile = { id: "ci-projects-" + Date.now(), name: "CI", color: "#589dce",
                          statuses: [{id:"todo",name:"To do",color:"#808080"}, {id:"done",name:"Done",color:"#2ad179"}] };
        function review(project) {
            return { id: project, title: project, status: "todo", externalId: "!8", externalProvider: "gitlab",
                     externalUrl: "https://git.invalid/" + project + "/api/-/merge_requests/8",
                     externalMeta: { project: project + "/api", issueType: "mr",
                         remoteDetails: {kind:"mr", state:"opened", mine:true, headSha:"abc1234", ciSha:"abc1234",
                                         ciHead:"abc1234", pipeline:"failed", ciRef:"113"} } };
        }
        profile.tasks = [review("one"), review("two")];
        compare(AppController.importProfileFromJson(JSON.stringify({profile:profile}), true), "");
        const imported = AppController.activeProfileId;
        verify(imported !== previous);
        try {
            // Profile import must reissue ids already used by another workspace.
            const tasks = AppController.tasks;
            const ids = {};
            for (let i = 0; i < tasks.rowCount(); ++i) {
                const index = tasks.index(i, 0);
                ids[tasks.data(index, tasks.roleOf("title"))] = tasks.data(index, tasks.roleOf("id"));
            }
            verify(!!ids.one && !!ids.two && ids.one !== ids.two);
            compare(AppController.ciOf(ids.one).state, "failed");
            compare(AppController.ciOf(ids.two).state, "failed");
            const p = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 360 }', host);
            p.taskId = ids.one;
            tryCompare(p, "ciState", "failed");
            verify(p.cached);
            const access = findChild(p, "task-ci-access");
            verify(access.visible && access.button.visible);
            compare(access.message, I18n.t("access.disconnected").arg("GitLab"));
            compare(p.access.row, "int-card-gitlab");
            compare(findChild(p, "task-ci-polling").text, "");
            verify(p.runKey.length > 0);
            verify(p.runKey !== AppController.ciOf(ids.two).key);
            const pop = createTemporaryQmlObject('import TodoCpp; CiPopover {}', host);
            const anchor = createTemporaryQmlObject('import QtQuick; Item { width: 200; height: 80 }', host);
            pop.openAt(anchor, ids.one);
            tryCompare(pop, "opened", true);
            const first = p.runKey;
            compare(pop.runKey, first);
            const embedded = findChild(pop, "task-ci");
            verify(embedded && embedded.visible && embedded.inspectFailure);
            compare(embedded.runKey, first);
            verify(!!p.ci.runAddress && p.ci.runAddress !== AppController.ciOf(ids.two).runAddress);
            const failed = [{id:"inaccessible",name:"no details",hasLog:false}];
            for (let i=1; i<=14; ++i)
                failed.push({id:String(i), name:"test" + i, hasLog:false, summary:"failed check " + i});
            AppController.ciJobsLoaded(ids.one, failed, "");
            tryCompare(embedded, "logJob", "1");
            compare(p.logJob, ""); // no automatic reads on the card
            embedded.openLog(failed[1]);
            embedded.inspectFailureLog();
            compare(embedded.logJob, ""); // stay folded
            embedded.showPage(embedded.jobsPerPage);
            embedded.openLog(failed[13]);
            const place = embedded.readingPlace();
            verify(!!place.run && !!place.job && place.job !== "13");
            embedded._reset();
            embedded.restoreReading(place);
            AppController.ciJobsLoaded(ids.one, failed, "");
            tryCompare(embedded, "logJob", "13");
            compare(embedded.firstJob, embedded.jobsPerPage);
            embedded._reset();
            embedded.restoreReading({run:"another attempt",job:place.job});
            AppController.ciJobsLoaded(ids.one, failed, "");
            tryCompare(embedded, "logJob", "1");
            settings.clear();
            findChild(embedded, "task-ci-access-settings").clicked();
            compare(settings.count, 1);
            compare(settings.signalArguments[0][0], "gitlab");
            compare(settings.signalArguments[0][1], "int-card-gitlab");
            tryCompare(pop, "visible", false);
            compare(embedded.inspectedRun, "");
            pop.openAt(anchor, ids.one);
            tryCompare(pop, "opened", true);
            compare(embedded.runKey, first);
            AppController.ciJobsLoaded(ids.one, [{id:"55",name:"test",hasLog:true}], "");
            p.logJob = "55";
            AppController.ciLogLoaded(ids.one, "55", "ERROR old attempt", "");
            compare(p.logText, "ERROR old attempt");
            const target = profile.tasks[0].externalUrl;
            AppController.setGitInfoForTest(ids.one, {prUrl:target, prState:"open", prNumber:8,
                                             prChecks:"failing", prChecksHead:"bca", prHeadSha:"bca", prSeenAt:new Date()});
            // A watcher update must reach both open surfaces without navigation
            // or an artificial refresh of the surrounding task document.
            // This git observation names the new head but has no GitLab run
            // id. It must not reuse a log address from the previous head.
            tryVerify(() => p.runKey !== first && p.ci.sha === "bca");
            tryCompare(pop, "runKey", p.runKey);
            compare(pop.ci.sha, "bca");
            tryCompare(p, "logText", "");
            compare(p.ciState, "failed");
            compare(p.jobs.length, 0);
            AppController.ciLogLoaded(ids.one, "55", "ERROR late reply", "");
            compare(p.logText, "");
            AppController.setGitInfoForTest(ids.one, {prUrl:target, prState:"open", prNumber:8,
                prChecks:"passing", prChecksHead:"bca", prHeadSha:"bca", prSeenAt:new Date()});
            tryCompare(p, "ciState", "success");
            tryCompare(pop, "ciState", "success");
            pop.close();
        } finally {
            AppController.activeProfileId = previous;
            AppController.deleteProfile(imported);
            AppController.clearPendingUndo();
        }
    }

    Component {
        id: entryFixture
        ReviewEntry {
            taskId: "example"
            target: ({project:"payments/gateway/core",provider:"gitlab",ref:"!278",branch:"fix/PAY-278-timeout",
                      targetBranch:"develop",threadCount:108,canReadCi:true})
            ciText: I18n.t("ci.state.failed")
            ciState: "failed"
            cached: false
            ciHint: ""
            localBranchName: "feature/PAY-278"
            property string opened: ""
            onRequested: section => opened = section
        }
    }

    function test_first_reveal_reserves_space_for_the_local_branch_label() {
        const card = createTemporaryObject(entryFixture, host, {
            width:356, visible:false, localBranchName:"fix/PAY-278-timeout"
        });
        const remote = findChild(card, "review-branch-name");
        const local = findChild(card, "review-local-branch");
        verify(local && remote && !local.visible);
        card.localBranchName = "feature/PAY-278";
        card.visible = true;
        tryVerify(() => local.visible && local.width > 0 && local.x > remote.x + Theme.spSm);
        card.localBranchName = card.target.branch;
        tryVerify(() => !local.visible && remote.visible);
    }

    function test_entry_keeps_local_and_remote_branches_and_click_targets_apart() {
        const card = createTemporaryObject(entryFixture, host, {width:362});
        const branch = findChild(card, "review-branch-name");
        const local = findChild(card, "review-local-branch");
        const changes = findChild(card, "task-ci-review");
        const comments = findChild(card, "task-review-discussions");
        verify(branch && local && changes && comments);
        for (const width of [362, 251, 762, 320]) {
            card.width = width;
            waitForRendering(card);
            const geometry = [width, branch.width, local.visible, local.width, changes.width, comments.width,
                              comments.mapToItem(card,comments.width,comments.height).x];
            tryVerify(() => branch.width > 40 && local.visible && local.width > 35 && !overlaps(
                Qt.rect(changes.x, changes.y, changes.width, changes.height),
                Qt.rect(comments.x, comments.y, comments.width, comments.height))
                && changes.width > 90 && comments.width > 90
                && comments.mapToItem(card,comments.width,comments.height).x <= card.width,
                1200, "Review entry, branches, buttons and right edge " + geometry.join(", "));
            compare(branch.text, "fix/PAY-278-timeout → develop");
            compare(local.text, card.localBranchName);
        }
        mouseClick(changes);
        compare(card.opened, "files");
        mouseClick(comments);
        compare(card.opened, "conversation");
        mouseClick(findChild(card, "task-review-ci"));
        compare(card.opened, "ci");
        const source = findChild(card, "review-entry-external");
        verify(source.visible);
        card.linkInHeader = true;
        tryVerify(() => !source.visible);
        verify(changes.visible && comments.visible && branch.visible && local.visible);
        card.linkInHeader = false;
        tryVerify(() => source.visible);
        card.localBranchName = card.target.branch;
        tryVerify(() => !local.visible);
    }

    function test_ci_jobs_are_paged_with_one_log_below_the_selected_job() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 325 }', host);
        p.taskId = "fixture";
        p.visible = true;
        const jobs = Array.from({length: 55}, (_,index) => ({
            id:String(index), name:"linux-release · " + index, hasLog:true, seconds:42
        }));
        AppController.ciJobsLoaded("fixture", jobs, "");
        const log = findChild(p, "task-ci-log");
        compare(p.jobs.length, 55);
        compare(p.throughJob, p.jobsPerPage);
        compare(p.jobTime(42), I18n.t("ci.dur.s").arg(42));
        verify(!findChild(p, "task-ci-job-52"));
        p.logJob = "2";
        AppController.ciLogLoaded("fixture", "2", "failure", "");
        const first = findChild(p, "task-ci-job-2");
        tryVerify(() => log.visible && first && p.openRow === first.parent && log.parent === p.openRow);
        p.showPage(p.jobsPerPage);
        tryVerify(() => !log.visible && !findChild(p, "task-ci-job-2"));
        compare(p.logJob,"");
        p.logJob = "13";
        p.logLoading = true;
        p.openLog(jobs[13]);
        verify(!p.logJob && !p.logLoading);
        AppController.ciLogLoaded("fixture", "13", "late answer", "");
        compare(p.logText,"");
        p.showPage(0);
        tryVerify(() => !!findChild(p, "task-ci-job-2"));
    }

    function test_ci_excerpt_is_selectable_searchable_and_stays_plain_text() {
        const panel = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 475; inspectFailure:true }', host);
        panel.taskId = "fixture";
        panel.visible = true;
        AppController.ciJobsLoaded("fixture", [{id:"12",name:"build",hasLog:true}], "");
        panel.logJob = "12";
        const text = "running\n".repeat(26) + "FAILED: <input>\nend\n".repeat(4);
        AppController.ciLogLoaded("fixture", "12", text, "");
        const log = findChild(panel, "task-ci-log-lines");
        const scroll = findChild(panel, "task-ci-log-view");
        const bar = findChild(panel, "task-ci-log-find");
        tryVerify(() => !!log && log.visible && log.width > 100 && scroll.contentY > 0);
        compare(log.text, text);
        compare(log.errorOffset, text.indexOf("FAILED"));
        log.forceActiveFocus();
        keySequence(StandardKey.SelectAll);
        tryCompare(log, "selectedText", text);
        log.deselect();
        keySequence(StandardKey.Find);
        tryCompare(bar, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(bar, "opened", false);
        compare(panel.logJob, "12");
        panel.openLog(panel.jobs[0]);
        compare(panel.logJob, "");
        compare(log.text, "");
    }

    function test_selecting_a_summary_ignores_the_previous_jobs_late_log() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 360 }', host);
        p.taskId = "fixture";
        p.jobs = [{id:"12",name:"build",hasLog:true}, {id:"31",name:"lint",hasLog:false,summary:"Trailing whitespace"}];
        p.logJob = "12";
        p.logLoading = true;
        p.openLog(p.jobs[1]);
        compare(p.logJob, "31");
        verify(!p.logLoading);
        AppController.ciLogLoaded("fixture", "12", "other output", "");
        compare(p.logText, "");
        compare(p._openJob.summary, "Trailing whitespace");
    }

    function test_hidden_without_a_pipeline_and_fills_from_signals() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 360 }', host);
        verify(p !== null);
        p.taskId = "no-such-task";
        verify(!p.visible, "no pipeline, no panel");
        // An answer for another task is not this panel's.
        AppController.ciJobsLoaded("other", [{ id: "1", name: "x", hasLog: true }], "");
        compare(p.jobs.length, 0);
        AppController.ciJobsLoaded("no-such-task", [{ id: "55", name: "test", stage: "test", seconds: 61, url: "https://g/j/55", hasLog: true }], "");
        compare(p.jobs.length, 1);
        p.logJob = "55";
        AppController.ciLogLoaded("no-such-task", "55", "ok\nFAILED: 1 test", "");
        compare(p.logText, "ok\nFAILED: 1 test");
        verify(AppController.isCiErrorLine("FAILED: 1 test"));
        // Another task: nothing carried over.
        p.taskId = "another";
        compare(p.jobs.length, 0);
        compare(p.logText, "");
    }

    // Dogfood 2026-10-22: a check read by `gh pr checks` (a PR only the git
    // watcher reads) has no log here: its row links to its page.
    function test_a_check_with_no_log_links_to_its_page() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskCiPanel { width: 360 }', host);
        p.taskId = "no-such-task";
        AppController.ciJobsLoaded("no-such-task", [{ id: "https://x/job/12", name: "test (windows)", seconds: 252,
                                                      url: "https://x/job/12", hasLog: false, state: "failure" }], "");
        compare(p.jobs.length, 1);
        p.visible = true;   // no pipeline behind the made-up task: shown by hand
        const link = findChild(p, "task-ci-job-link");
        verify(link !== null);
        verify(link.visible, "no link to the check's page");
        compare(link.url, "https://x/job/12");
    }

    // The card's CI popover stays in the window (dogfood 2026-10-22): on the
    // last column it ran past the right edge and over the card below.
    function popRect(pop, anchor) {
        const at = anchor.mapToItem(null, pop.x, pop.y);
        return Qt.rect(at.x, at.y, pop.width, pop.height);
    }
    function overlaps(a, b) {
        return a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;
    }
    function inside(r) {
        return r.x >= 0 && r.y >= 0 && r.x + r.width <= tc.width && r.y + r.height <= tc.height;
    }
    function test_the_popover_stays_in_the_window() {
        const pop = createTemporaryQmlObject('import TodoCpp; CiPopover {}', host);
        const card = createTemporaryQmlObject('import QtQuick; Rectangle { x: 690; y: 100; width: 200; height: 80 }', host);
        const below = createTemporaryQmlObject('import QtQuick; Rectangle { x: 690; y: 192; width: 200; height: 80 }', host);
        // The last column: beside the card, not past the edge, not over the next card.
        pop.openAt(card, "no-such-task");
        tryVerify(() => pop.opened, 1000);
        let r = popRect(pop, card);
        verify(inside(r), "past the window: " + JSON.stringify(r));
        verify(!overlaps(r, Qt.rect(below.x, below.y, below.width, below.height)), "over the card below");
        verify(!overlaps(r, Qt.rect(card.x, card.y, card.width, card.height)), "over its own card");
        pop.close();
        tryVerify(() => !pop.visible, 1000);
        // The last card at the bottom: still in the window.
        card.y = tc.height - 90;
        pop.openAt(card, "no-such-task");
        tryVerify(() => pop.opened, 1000);
        r = popRect(pop, card);
        verify(inside(r), "past the bottom: " + JSON.stringify(r));
        pop.close();
        tryVerify(() => !pop.visible, 1000);
        // A card with room: under it, as before.
        card.x = 40; card.y = 100;
        pop.openAt(card, "no-such-task");
        tryVerify(() => pop.opened, 1000);
        compare(pop.y, card.height + Theme.spXs);
        compare(pop.x, Theme.spXl);
        // At the bottom of a column with room on the right: above the card.
        pop.close();
        tryVerify(() => !pop.visible, 1000);
        card.y = tc.height - 90;
        pop.openAt(card, "no-such-task");
        tryVerify(() => pop.opened, 1000);
        r = popRect(pop, card);
        verify(inside(r), "past the bottom: " + JSON.stringify(r));
        verify(!overlaps(r, Qt.rect(card.x, card.y, card.width, card.height)), "over its own card");
        pop.close();
    }
}
