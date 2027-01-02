// Who owns what the task's PR changes (CODEOWNERS, dogfood 2026-10-19):
// hidden while nothing is known, each need with its owners and their state,
// "Кого пингануть" with the handles, and the sidebar rows that come from the
// same report. Read only — nobody is asked for a review.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskOwnersPanel"
    when: windowShown
    visible: true
    width: 420
    height: 600

    Item { id: host; anchors.fill: parent }

    readonly property string repo: "/qmltest-owners-repo"
    property string taskId: ""
    property string branch: ""

    function init() {
        const d = AppController.newTaskDraft("todo");
        d.title = "Owners probe";
        d.branch = "owners-probe-" + Date.now();
        verify(AppController.saveTask(d));
        tc.taskId = d.id;
        tc.branch = d.branch;
    }
    function cleanup() {
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, ({}));
        AppController.setCodeOwnersReportForTest(tc.repo + "-second", tc.branch, ({}));
        AppController.deleteTask(tc.taskId);
    }

    function report(toPing) {
        return {
            found: true,
            location: ".github/CODEOWNERS",
            flavor: "github",
            prNumber: 41,
            prUrl: "https://github.com/o/n/pull/41",
            prTitle: "Owners probe",
            toPing: toPing,
            requirements: [{
                section: "", optional: false, approvals: 1, approvedCount: 0, state: "pending",
                files: ["src/a.cpp", "src/b.cpp"],
                owners: [{ handle: "@alice", state: "approved" }, { handle: "@org/core", state: "missing" }]
            }]
        };
    }

    function test_hidden_until_a_report_then_owners_and_who_to_ping() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        verify(p !== null);
        p.taskId = tc.taskId;
        verify(!p.visible, "nothing known, no panel");
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@org/core"]));
        tryVerify(() => p.visible, 1000, "the report did not reach the panel");
        compare(p.requirements.length, 1);
        tryVerify(() => findChild(p, "task-owners-owner") !== null, 1000);
        const list = findChild(p, "task-owners-ping-list");
        verify(list !== null);
        compare(list.text, "@org/core");
        verify(findChild(p, "task-owners-ping").visible);
        verify(!findChild(p, "task-owners-allset").visible);

        // Everyone approved or asked: nothing left to ping.
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report([]));
        tryVerify(() => findChild(p, "task-owners-allset").visible, 1000);
        verify(!findChild(p, "task-owners-ping").visible);
    }

    function test_two_projects_with_the_same_pr_number_remain_distinct() {
        const panel = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        panel.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@first"]));
        const other = report(["@second"]);
        other.prUrl = "https://github.com/o/worker/pull/41";
        AppController.setCodeOwnersReportForTest(tc.repo + "-second", tc.branch, other);
        tryVerify(() => panel.reports.length === 2, 1000);
        const picker = findChild(panel, "task-owners-projects");
        verify(picker.visible);
        compare(panel.position, -1);
        compare(panel.toPing.length, 0);
        picker.currentIndex = 1;
        picker.activated(1);
        compare(panel.report.prUrl, other.prUrl);
        compare(panel.toPing[0], "@second");
        AppController.setCodeOwnersReportForTest(tc.repo + "-second", tc.branch, ({}));
        tryCompare(panel, "position", -1);
        verify(picker.visible);
        compare(panel.activeReviewer, "");
        picker.currentIndex = 0;
        picker.activated(0);
        compare(panel.activeReviewer, "@first");
    }

    function test_owner_files_and_reviewer_keep_identity_in_a_narrow_panel() {
        const panel = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 235 }', host);
        panel.taskId = tc.taskId;
        const info = report(["@first", "@org/reviewers"]);
        const req = info.requirements[0];
        req.files = [];
        for (let i = 1; i <= 25; ++i) req.files.push("src/checks/payments/Owner" + i + ".cpp");
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, info);
        tryVerify(() => panel.hasReport && panel.visible);
        compare(panel.activeReviewer, "");
        const names = findChild(panel, "task-owners-ping-list");
        tryVerify(() => names.width > 0 && names.width <= panel.width && names.lineCount >= 1);
        const button = findChild(panel, "task-owners-files");
        tryVerify(() => button && button.visible && button.height > 0);
        mouseClick(button);
        const files = findChild(panel, "task-owners-file-list");
        tryCompare(files, "opened", true);
        verify(files.fact.includes("Owner25.cpp"));
        keyClick(Qt.Key_Escape);
        tryCompare(files, "visible", false);
        const reviewer = findChild(panel, "task-owners-reviewer");
        reviewer.activated(1);
        compare(panel.activeReviewer, "@org/reviewers");
        info.toPing = ["@org/reviewers", "@first"];
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, info);
        compare(panel.activeReviewer, "@org/reviewers");
        info.toPing = ["@first"];
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, info);
        compare(panel.activeReviewer, "");
        verify(!findChild(panel, "task-owners-request").enabled);
    }

    function test_long_review_target_keeps_cancel_and_blocks_a_stale_request() {
        const previous = AppController.language;
        try {
            AppController.language = "ru";
            const panel = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
            panel.taskId = tc.taskId;
            verify(!findChild(panel, "owner-review-confirm"), "no review form before a report arrives");
            AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@sam"]));
            tryVerify(() => panel.hasReport && panel.visible);
            const dialog = findChild(panel, "owner-review-confirm");
            verify(!!dialog);
            dialog.snapshot = {task: tc.taskId, key: "old", handle: "@sam", gitlab: true,
                               url: "https://git.example.invalid/" + "a-long-project/".repeat(180) + "-/merge_requests/41",
                               head: "a".repeat(40)};
            dialog.open();
            tryCompare(dialog, "opened", true);
            const cancel = findChild(dialog, "owner-review-cancel");
            const send = findChild(dialog, "owner-review-send");
            const scroll = findChild(dialog, "small-dialog-scroll");
            verify(cancel.visible && send.visible && !send.enabled);
            const fact = findChild(dialog, "small-dialog-fact");
            verify(fact.readOnly && fact.selectByMouse && fact.text.includes(dialog.snapshot.url));
            tryVerify(() => scroll.height > 0 && scroll.contentHeight > scroll.height);
            verify(dialog.height <= tc.height);
            const bottom = cancel.mapToItem(host, 0, cancel.height).y;
            verify(bottom <= tc.height && bottom >= cancel.height);
            const y = cancel.mapToItem(dialog.contentItem, 0, cancel.height).y;
            keyClick(Qt.Key_PageDown);
            tryVerify(() => scroll.contentY > 0);
            compare(cancel.mapToItem(dialog.contentItem, 0, cancel.height).y, y);
            keyClick(Qt.Key_Escape);
            tryCompare(dialog, "visible", false);
            tryVerify(() => !dialog.snapshot.key);
        } finally {
            AppController.language = previous;
        }
    }

    function test_no_codeowners_file_says_so() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch,
            { found: false, location: "", requirements: [], toPing: [], prNumber: 41, prUrl: "https://github.com/o/n/pull/41" });
        tryVerify(() => p.visible, 1000);
        const empty = findChild(p, "task-owners-empty");
        verify(empty.visible);
        compare(empty.text, I18n.t("owners.notFound"));
    }

    function test_sidebar_rows_and_wrote_hides_one() {
        const b = createTemporaryQmlObject('import TodoCpp; SidebarPings { width: 260 }', host);
        verify(b !== null);
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@org/core", "@bob"]));
        tryVerify(() => b.owners.filter(o => o.prNumber === 41).length === 2, 1000, "owner rows missing");
        verify(b.hasAny);
        if (b.open) tryVerify(() => findChild(b, "sidebar-owner-ping") !== null, 1000, "no row drawn");
        const row = b.owners.find(o => o.handle === "@bob" && o.prNumber === 41);
        AppController.dismissCodeOwnerPing(row.key);
        tryVerify(() => b.owners.filter(o => o.prNumber === 41).length === 1, 1000, "wrote did not hide the row");
        compare(b.owners.filter(o => o.prNumber === 41)[0].handle, "@org/core");
    }

    // Why there is no report (dogfood 2026-10-20): one quiet line with the
    // reason and the fix, and no owners block around it.
    function test_reason_line_says_why_and_how_to_fix() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch,
            { reason: "noAccess", host: "gitlab.company.ru", flavor: "gitlab", prNumber: 0, prUrl: "" });
        tryVerify(() => p.visible, 1000, "a reason alone did not show the panel");
        const line = findChild(p, "task-owners-reason");
        verify(line !== null && line.visible);
        compare(line.text, I18n.t("owners.reason.noAccess.gitlab").arg("gitlab.company.ru"));
        verify(line.text.indexOf("gitlab.company.ru") >= 0);
        verify(line.text.indexOf("%1") < 0);
        verify(!findChild(p, "task-owners-empty").visible, "no 'no CODEOWNERS' under a reason");
        verify(!findChild(p, "task-owners-ping").visible);

        // The token sees the MR but not the files: a different line.
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch,
            { reason: "noRepoAccess", host: "gitlab.company.ru", flavor: "gitlab", prNumber: 7, prUrl: "https://gitlab.company.ru/g/a/-/merge_requests/7" });
        tryCompare(line, "text", I18n.t("owners.reason.noRepoAccess"), 1000);

        // A report replaces the reason.
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@org/core"]));
        tryVerify(() => !line.visible, 1000);
        compare(p.reason, "");
    }

    function test_github_reason_names_github_and_no_cli() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch,
            { reason: "noAccess", host: "github.com", flavor: "github", prNumber: 0, prUrl: "" });
        const line = findChild(p, "task-owners-reason");
        tryVerify(() => line.visible, 1000);
        compare(line.text, I18n.t("owners.reason.noAccess.github").arg("github.com"));
    }

    function test_no_codeowners_names_the_target_branch() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch,
            { found: false, location: "", requirements: [], toPing: [], baseRef: "develop", prNumber: 41, prUrl: "https://github.com/o/n/pull/41" });
        const empty = findChild(p, "task-owners-empty");
        tryVerify(() => empty.visible, 1000);
        compare(empty.text, I18n.t("owners.notFoundIn").arg("develop"));
        verify(!findChild(p, "task-owners-reason").visible);
    }

    function test_report_removed_hides_the_panel() {
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, report(["@org/core"]));
        tryVerify(() => p.visible, 1000);
        // Merged: the watcher sends an empty report, and the panel goes.
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, ({}));
        tryVerify(() => !p.visible, 1000);
    }
}
