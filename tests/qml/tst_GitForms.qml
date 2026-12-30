// Synthetic Git snapshots only. No discovery, checkout inspection, binding or repository writes.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "GitForms"
    when: windowShown
    visible: true
    width: 710
    height: 465

    Item { id: host; anchors.fill: parent }
    readonly property var paths: [
        "C:/code/payments/api", "C:/code/worktrees/release/api",
        "ssh://example.invalid/srv/build/api"
    ]

    function request() {
        return { owner: AppController.activeProfileId, token: "synthetic-only", link: true,
            name: "fix/PAY-211", taskId: "pay-1", choices: paths.map((path, i) => ({
                repoPath: path, branch: "release-" + i, remote: i === 2, headSha: "0123456789abcdef"
            })) };
    }

    function field(view, key) {
        const control = findChild(view, key);
        verify(!!control, key);
        return control;
    }

    function test_checkout_and_task_keep_distinct_addresses() {
        const view = createTemporaryQmlObject("import TodoCpp; GitContextDialog {}", host);
        const repo = field(view, "git-context-repo");
        const task = field(view, "git-context-task");
        const apply = field(view, "git-context-apply");
        view.request = request();
        repo.currentIndex = 1;
        view.rows = ["finance", "infra", "payments"].map((project, i) => ({
            id: "local-" + i, key: "PAY-211", label: "PAY-211", title: "Retry",
            project: project, domain: "jira" + i + ".example.invalid", total: 3, exactCount: 3
        }));
        task.currentIndex = -1;
        view.open();
        tryCompare(view, "opened", true);
        compare(repo.displayText, paths[1]);
        compare(field(view, "git-context-copy-path").value, paths[1]);
        compare(field(view, "git-context-copy-branch").value, "release-1");
        verify(!apply.enabled);
        task.forceActiveFocus();
        task.popup.open();
        tryCompare(task.popup, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(task.popup, "visible", false);
        verify(view.opened);
        task.currentIndex = 1;
        verify(task.displayText.includes("infra"));
        verify(task.displayText.includes("jira1.example.invalid"));
        verify(apply.enabled);
        field(view, "git-context-search").text = "PAY-211";
        view.navigationKey = "checkout-only";
        view.remember();
        compare(view.history["checkout-only"].task.id, "local-1");
        view.stale = true;
        verify(!apply.enabled);
        keyClick(Qt.Key_Escape);
        tryCompare(view, "visible", false);
    }

    function test_tasks_with_the_same_title_number_project_and_host_still_have_distinct_ids() {
        const box = createTemporaryQmlObject("import TodoCpp; GitChoiceBox { taskMode: true; width: 430 }", host);
        box.model = ["task-A", "task-B"].map(id => ({
            id: id, title: "Retry", key: "PAY-211", label: "PAY-211", domain: "jira.example.invalid", project: "pay"
        }));
        box.currentIndex = 0;
        verify(box.displayText.includes("task-A"));
        box.currentIndex = 1;
        verify(box.displayText.includes("task-B"));
    }

    function test_branch_requires_fresh_tree_valid_name_and_explicit_dirty_consent() {
        const view = createTemporaryQmlObject("import TodoCpp; GitWorkDialog {}", host);
        const name = field(view, "git-work-name");
        const repo = field(view, "git-work-repo");
        const keep = field(view, "git-work-keep");
        const accept = field(view, "git-work-submit");
        const data = request();
        view.request = data;
        repo.currentIndex = 0;
        view.path = paths[0];
        view.tree = { branch: "develop", sha: "0123456789", dirty: 2 };
        view.open();
        tryCompare(view, "opened", true);
        verify(keep.visible);
        name.text = data.name;
        verify(!accept.enabled);
        keep.checked = true;
        verify(accept.enabled);
        for (const invalid of ["develop", "bad name", "bad//name", "a..b", "fix/a.lock", "-new", " x", "x ", "a\\b"]) {
            name.text = invalid;
            verify(!!view.nameError, invalid);
            verify(!accept.enabled, invalid);
        }
        name.text = "fix/another";
        name.cursorPosition = 3;
        view.draftKey = "this-worktree";
        view.defaultName = data.name;
        view.remember();
        compare(view.drafts[view.draftKey].text, "fix/another");
        compare(view.drafts[view.draftKey].cursor, 3);
        const address = view.taskAddress();
        name.textEdited();
        verify(!keep.checked);
        keep.checked = true;
        repo.currentIndex = 2;
        verify(!accept.enabled);
        repo.currentIndex = 0;
        verify(accept.enabled);
        view.request = Object.assign({}, data, { owner: "other-profile" });
        verify(address !== view.taskAddress());
        verify(!accept.enabled);
        view.request = {};
        view.close();
        tryCompare(view, "visible", false);
    }

    function test_failed_ssh_inspection_never_offers_local_file_options() {
        const view = createTemporaryQmlObject("import TodoCpp; GitWorkDialog {}", host);
        const retry = field(view, "git-work-retry");
        const untracked = field(view, "git-work-untracked");
        const name = field(view, "git-work-name");
        const repo = field(view, "git-work-repo");
        const data = request();
        data.name = "";
        view.request = data;
        repo.currentIndex = 2;
        view.path = paths[2];
        name.text = "release";
        view.open();
        tryCompare(view, "opened", true);
        verify(view.remote);
        verify(!view.ready);
        verify(retry.visible);
        verify(!untracked.visible);
        view.pending = true;
        verify(!retry.visible);
        view.tree = { sha: "123", branch: "fix", remote: true };
        view.pending = false;
        verify(view.ready);
        verify(!untracked.visible);
        repo.currentIndex = 1;
        view.path = paths[1];
        view.tree = { sha: "456", branch: "fix" };
        verify(untracked.visible);
        view.request = {};
        view.close();
        tryCompare(view, "visible", false);
    }

    function test_repo_picker_keeps_paths_through_filter_and_escape() {
        const view = createTemporaryQmlObject("import TodoCpp; GitRepoPicker {}", host);
        const list = field(view, "git-repo-choices");
        const filter = field(view, "git-repo-filter");
        view.choices = Array.from({length: 9}, (_, i) => ({ path: "/checkout/" + i, branch: "fix-" + i }));
        view.open();
        tryCompare(view, "opened", true);
        verify(filter.visible);
        tryCompare(filter, "activeFocus", true);
        keyClick(Qt.Key_Down);
        tryCompare(list, "activeFocus", true);
        compare(list.currentIndex, 0);
        keyClick(Qt.Key_Space);
        compare(view.selected.join(","), "/checkout/0");
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Space);
        compare(view.selected.join(","), "/checkout/0,/checkout/1");
        filter.text = "fix-8";
        compare(list.count, 1);
        list.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(view.selected.join(","), "/checkout/0,/checkout/1,/checkout/8");
        keyClick(Qt.Key_Escape);
        tryCompare(view, "visible", false);
        view.open();
        tryCompare(view, "opened", true);
        compare(filter.text, "fix-8");
        compare(view.selected.length, 3);
        filter.clear();
        compare(list.count, 9);
        view.close();
        tryCompare(view, "visible", false);
    }

    function test_repo_picker_bulk_selection_stays_within_the_filter() {
        const view = createTemporaryQmlObject("import TodoCpp; GitRepoPicker {}", host);
        const list = field(view, "git-repo-choices");
        const filter = field(view, "git-repo-filter");
        view.choices = Array.from({length: 8}, (_, i) => ({
            path: "/checkout/" + i, branch: i < 6 ? "release" : "fix-" + i
        }));
        view.selected = ["/checkout/0"];
        view.open();
        tryCompare(view, "opened", true);
        filter.text = "fix-";
        tryCompare(list, "count", 2);
        filter.forceActiveFocus();
        keyClick(Qt.Key_Down);
        tryCompare(list, "activeFocus", true);
        keyClick(Qt.Key_A, Qt.ControlModifier);
        tryCompare(view, "allShownSelected", true);
        compare(view.selected.join(","), "/checkout/0,/checkout/6,/checkout/7");
        view.selectShown(false);
        compare(view.selected.join(","), "/checkout/0");
        keyClick(Qt.Key_Up);
        tryCompare(filter, "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(filter, "text", "");
        verify(view.opened);
        compare(list.count, 8);
        keyClick(Qt.Key_Escape);
        tryCompare(view, "visible", false);
    }

    function test_working_line_keyboard_menu_closes_when_branch_changes() {
        const line = createTemporaryQmlObject("import TodoCpp; GitWorkingLine { width: 580 }", host);
        line.repo = paths[1];
        line.sha = "0123456789abcdef";
        line.branch = "fix/PAY-211";
        const menu = field(line, "git-line-menu");
        const action = field(line, "git-working-branch-action");
        action.forceActiveFocus();
        tryCompare(action, "activeFocus", true);
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        tryCompare(menu, "opened", true);
        line.branch = "release";
        tryCompare(menu, "visible", false);
        const repo = field(line, "topbar-git-context");
        mouseClick(repo, repo.width / 2, repo.height / 2, Qt.RightButton);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
    }

    function test_line_disambiguates_worktrees_and_reports_the_actual_check_state() {
        const line = createTemporaryQmlObject("import TodoCpp; GitWorkingLine { width: 355 }", host);
        compare(line.shortPath(paths[0], paths), "payments/api");
        compare(line.shortPath("C:\\work\\release\\api", []), "api");
        line.pr = { number: 481, state: "open", url: "https://gitlab.example.invalid/core/api/-/merge_requests/481",
                    checks: "unknown" };
        compare(line.prText, "MR !481");
        line.pr = { number: 481, state: "open", flavor: "gitlab", checks: "failing" };
        compare(line.prText, "MR !481 · CI " + I18n.t("topbar.ci.failing"));
        line.stale = true;
        verify(line.staleTip.includes(I18n.t("git.line.stale")));
        verify(!field(line, "topbar-pr-badge").enabled);
    }
}
