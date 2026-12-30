// Merge / pull requests in Settings → Integrations (APP-242): GitHub's are off
// until switched on, which ones come in is the person's pick, and whether
// their cards may be moved here is a switch of its own, off by default.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ReviewSettings"
    when: windowShown
    visible: true
    width: 900
    height: 1400

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""
    function init() {
        savedSettings = AppController.appSettingsJson;
        AppController.appSettingsJson = "{}";
    }
    function cleanup() {
        AppController.appSettingsJson = savedSettings;
    }

    function find(root, name) {
        if (root.objectName === name) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], name);
            if (r) return r;
        }
        return null;
    }

    // Mark trackers connected: their settings rows show only then (DG-093).
    function connect(ids) {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.integrations = s.integrations || ({});
        for (const id of ids) s.integrations[id] = Object.assign({}, s.integrations[id], { connected: true });
        AppController.appSettingsJson = JSON.stringify(s);
    }
    // The tracker's detail, connected and picked in the list.
    function openCard(id) {
        connect([id]);
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { anchors.fill: parent }', host);
        sv.activeSection = "integrations";
        let card = null;
        sv.pickedTracker = id;
        tryVerify(function () { card = find(sv, "int-card-" + id); return card !== null; }, 2000, id + " card");
        tryVerify(function () { return card.visible; }, 1000);
        return card;
    }

    function conf(id) {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        return (s.integrations && s.integrations[id]) || {};
    }

    function test_github_pull_requests_are_off_until_switched_on() {
        const card = openCard("github");
        const pull = find(card, "int-review-pull-github");
        const roles = find(card, "int-review-roles-github");
        const movable = find(card, "int-review-movable-github");
        verify(pull && roles && movable);
        verify(pull.visible);
        verify(!pull.checked, "pull requests start switched on");
        verify(!roles.visible && !movable.visible, "nothing to pick while they do not come in");
        pull.toggled(true);
        tryVerify(function () { return conf("github").pullRequests === true; }, 1000);
        tryVerify(function () { return roles.visible && movable.visible; }, 1000);
        // The default: assigned to me and to review, not my own.
        verify(find(card, "int-review-role-github-assignee").on);
        verify(find(card, "int-review-role-github-reviewer").on);
        verify(!find(card, "int-review-role-github-author").on);
    }

    function test_jump_to_review_roles_uses_the_named_provider_without_enabling_it() {
        connect(["jira", "github", "gitlab"]);
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { width: 770; height: 480 }', host);
        sv.pickedTracker = "jira";
        const entry = {section: "integrations", provider: "github", key: "settings.int.review.prRoles"};
        verify(sv.revealItem(entry));
        tryCompare(sv, "_reveal", null, 3000);
        compare(sv.pickedTracker, "github");
        const pull = find(sv, "int-review-pull-github");
        verify(pull.visible && pull.activeFocus && !pull.checked);
        keyClick(Qt.Key_Space);
        tryVerify(() => conf("github").pullRequests === true);
        verify(sv.revealItem(entry));
        tryCompare(sv, "_reveal", null, 3000);
        const author = find(sv, "int-review-role-github-author-click");
        verify(author.activeFocus && !author.checked);
        compare(author.Accessible.role, Accessible.CheckBox);
        keyClick(Qt.Key_Space);
        tryVerify(() => conf("github").prRoles === "assignee,reviewer,author");
        const list = find(sv, "settings-body-scroll");
        for (const role of ["author", "assignee", "reviewer"]) {
            const chip = find(sv, "int-review-role-github-" + role);
            const pos = chip.mapToItem(list, 0, 0);
            verify(pos.x >= 0 && pos.x + chip.width <= list.width, role);
        }
        sv.searchText = "мои mr";
        verify(sv._openFirstMatch());
        tryCompare(sv, "_reveal", null, 3000);
        compare(sv.pickedTracker, "gitlab");
        verify(find(sv, "int-review-role-gitlab-author-click").activeFocus);
        verify(!find(sv, "int-review-role-gitlab-author").on);
        verify(conf("gitlab").mrRoles === undefined);
    }

    function test_gitlab_roles_and_movable_are_written_to_its_config() {
        const card = openCard("gitlab");
        verify(!find(card, "int-review-pull-gitlab").visible, "GitLab has no on/off key: its requests come by roles");
        const movable = find(card, "int-review-movable-gitlab");
        verify(movable.visible && !movable.checked, "cards are not movable by default");
        verify(!find(card, "int-review-role-gitlab-author").on);
        find(card, "int-review-role-gitlab-author-click").activated();
        tryVerify(function () { return conf("gitlab").mrRoles === "assignee,reviewer,author"; }, 1000, JSON.stringify(conf("gitlab")));
        find(card, "int-review-role-gitlab-reviewer-click").activated();
        tryVerify(function () { return conf("gitlab").mrRoles === "assignee,author"; }, 1000, JSON.stringify(conf("gitlab")));
        movable.toggled(true);
        tryVerify(function () { return conf("gitlab").reviewMovable === true; }, 1000);
        tryVerify(function () { return movable.checked; }, 1000);
    }

    // On by default: a request that closes a Jira ticket shows on its card
    // (APP-293); the switch keeps them apart (0.9.4).
    function test_gitlab_folding_is_on_and_the_switch_writes_it() {
        const card = openCard("gitlab");
        const fold = find(card, "int-review-fold-gitlab");
        verify(fold && fold.visible);
        verify(fold.checked, "requests fold into their ticket by default");
        compare(fold.hint, I18n.t("settings.int.review.fold.hint"));
        fold.toggled(false);
        tryVerify(function () { return conf("gitlab").reviewFold === false; }, 1000, JSON.stringify(conf("gitlab")));
        tryVerify(function () { return !fold.checked; }, 1000);
        compare(fold.hint, I18n.t("settings.int.review.fold.hintOff"));
        compare(AppController.reviewFoldOn("gitlab"), false);
        fold.toggled(true);
        tryVerify(function () { return AppController.reviewFoldOn("gitlab"); }, 1000);
    }

    // The coach mark (0.9.4): two steps, and every way out marks it read.
    function test_fold_coachmark_walks_two_steps() {
        AppController.setCoachMarksEnabled(true);
        AppController.forgetCoachMarks("");
        verify(AppController.offerCoachMark("reviewFold", { taskId: "jira-HT-1" }));
        const anchor = createTemporaryQmlObject('import QtQuick; Rectangle { width: 260; height: 120 }', host);
        const cm = createTemporaryQmlObject('import TodoCpp; ReviewFoldCoachmark {}', anchor);
        cm.anchor = anchor;
        cm.hint = { id: "reviewFold", taskId: "jira-HT-1", issueKey: "HT-1", provider: "gitlab", providerName: "GitLab", mr: "!17" };
        cm.open();
        tryVerify(function () { return cm.opened; }, 1000);
        const body = find(cm.contentItem, "coachmark-body");
        verify(body.text.indexOf("!17") >= 0 && body.text.indexOf("HT-1") >= 0 && body.text.indexOf("GitLab") >= 0, body.text);
        compare(find(cm.contentItem, "coachmark-title").text, I18n.t("foldhint.title"));
        compare(find(cm.contentItem, "coachmark-badge").text, I18n.t("coach.badge").arg(1).arg(2).toUpperCase());
        find(cm.contentItem, "coachmark-secondary").clicked();
        compare(cm.step, 2);
        compare(find(cm.contentItem, "coachmark-title").text, I18n.t("foldhint.title2"));
        compare(find(cm.contentItem, "coachmark-primary").text, I18n.t("coach.openSettings"));
        find(cm.contentItem, "coachmark-secondary").clicked();
        compare(cm.step, 1);
        find(cm.contentItem, "coachmark-primary").clicked();
        tryVerify(function () { return !cm.visible; }, 1000);
        compare(Object.keys(AppController.coachMark).length, 0);
        verify(AppController.coachMarkSeen("reviewFold"));
        AppController.forgetCoachMarks("");
        AppController.setCoachMarksEnabled(false);
    }

    function test_a_tracker_without_requests_shows_none_of_it() {
        const card = openCard("jira");
        verify(!find(card, "int-review-pull-jira").visible);
        verify(!find(card, "int-review-roles-jira").visible);
        verify(!find(card, "int-review-movable-jira").visible);
        verify(!find(card, "int-review-fold-jira").visible);
    }

    function test_strings_exist_in_both_languages() {
        const keys = ["settings.int.review.pull", "settings.int.review.roles", "settings.int.review.movable",
                      "settings.int.review.movable.hint", "settings.int.review.role.author",
                      "settings.int.review.role.assignee", "settings.int.review.role.reviewer",
                      "settings.int.review.fold", "settings.int.review.fold.hint", "settings.int.review.fold.hintOff",
                      "foldhint.title", "foldhint.body", "foldhint.title2", "foldhint.body2",
                      "foldhint.how", "foldhint.tip"];
        for (let i = 0; i < keys.length; ++i) {
            verify(I18n.dict.en[keys[i]] !== undefined, keys[i] + " missing in en");
            verify(I18n.dict.ru[keys[i]] !== undefined, keys[i] + " missing in ru");
        }
    }
}
