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
        AppController.setForgeWriteEnabled("github", false);
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, ({}));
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

    function test_write_actions_hidden_by_default_and_shown_when_enabled() {
        AppController.setForgeWriteEnabled("github", false);
        const r = report(["@org/core"]);
        r.source = "tracker";
        const p = createTemporaryQmlObject('import TodoCpp; TaskOwnersPanel { width: 380 }', host);
        p.taskId = tc.taskId;
        AppController.setCodeOwnersReportForTest(tc.repo, tc.branch, r);
        tryVerify(() => p.visible, 1000);
        compare(p.writeEnabled, false, "write disabled by default");
        compare(findChild(p, "task-owners-request").visible, false);
        AppController.setForgeWriteEnabled("github", true);
        tryVerify(() => p.writeEnabled, 1000);
        tryVerify(() => findChild(p, "task-owners-request").visible, 1000);
        AppController.setForgeWriteEnabled("github", false);
        tryVerify(() => !p.writeEnabled, 1000);
        tryVerify(() => !findChild(p, "task-owners-request").visible, 1000);
    }
}
