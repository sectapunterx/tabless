// Errors & sync (0.8.1, R2-032…054): the conflict table, the tracker problem
// strip and first load, the sync indicator words, the timer and update lines
// in the sidebar, what's new once after an update.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/WhatsNew.js" as WhatsNew

TestCase {
    id: tc
    name: "ErrorsSync"
    when: windowShown
    visible: true
    width: 900
    height: 700

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""
    property var made: []
    function init() {
        savedSettings = AppController.appSettingsJson;
        made = [];
    }
    function cleanup() {
        for (const id of made) {
            AppController.stopTaskTimer(id);
            AppController.deleteTask(id);
        }
        AppController.clearPendingUndo();
        AppController.appSettingsJson = savedSettings;
    }
    function mkTask(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        AppController.saveTask(d);
        tc.made.push(d.id);
        return d.id;
    }

    // ── R2-032: one table, per-field pick ──
    function conflictTask() {
        return { id: "es-conflict-1", title: "Mine title", desc: "mine body", priority: "P2", status: "prog",
                 labels: [{ id: "auth" }],
                 ticket: { provider: "github", key: "APP-101", conflict: true, conflicts: ["status", "title"],
                           remoteTitle: "Their title", remoteColumn: "review", remoteStatus: "In review",
                           updatedAt: new Date() } };
    }
    function test_conflict_is_one_table_with_a_pick_per_field() {
        const dlg = createTemporaryQmlObject('import TodoCpp; SyncConflictDialog { }', host);
        dlg.showFor(conflictTask());
        tryCompare(dlg, "opened", true);
        // opened precedes the first polish of the two positioners. The
        // pointer needs the rendered cell and its actual window position.
        waitForRendering(dlg.contentItem);
        compare(dlg.rows.length, 2);
        verify(findChild(dlg.contentItem, "sync-conflict-title").text.indexOf("APP-101") === 0);
        // Every row starts on the local value: nothing changes by itself.
        compare(dlg.pickOf("status"), "mine");
        compare(dlg.pickOf("title"), "mine");
        verify(!dlg.savesText);
        verify(findChild(dlg.contentItem, "sync-conflict-theirs-status").text.includes("In review"));
        mouseClick(findChild(dlg.contentItem, "sync-conflict-theirs-title"));
        compare(dlg.pickOf("title"), "theirs");
        verify(dlg.savesText);
        verify(findChild(dlg.contentItem, "sync-conflict-unchanged").text.includes(I18n.t("conflict.keptInNotes")));
        // The keyboard picks too: Right takes the tracker's side of the row.
        keyClick(Qt.Key_Right);
        compare(dlg.pickOf(dlg.rows[dlg._row].field), "theirs");
        verify(findChild(dlg.contentItem, "sync-conflict-unchanged").text.indexOf("auth") >= 0, "labels not named");
        for (const n of ["sync-conflict-later", "sync-conflict-all-theirs", "sync-conflict-all-mine", "sync-conflict-apply"])
            verify(findChild(dlg.contentItem, n) !== null, n);
        mouseClick(findChild(dlg.contentItem, "sync-conflict-later"));
        tryCompare(dlg, "visible", false);
    }

    function test_conflict_confirmation_tracks_status_and_orphaned_ticket() {
        const d = createTemporaryQmlObject('import TodoCpp; SyncConflictDialog {}', host);
        const t = conflictTask();
        // Keep the synthetic ticket and the real permission model in sync.
        // This fixture never invokes apply(), and cleanup restores the settings.
        AppController.setTrackerWriteEnabled(t.ticket.provider, true);
        verify(IntegrationActivity.canPublishStatus(t.ticket));
        d.showFor(t);
        tryCompare(d, "opened", true);
        verify(d.writable);
        const apply = findChild(d.contentItem, "sync-conflict-apply");
        const notice = findChild(d.contentItem, "sync-conflict-status-action");
        verify(d.sendsStatus && notice.visible);
        compare(apply.text, I18n.t("conflict.applyAndSend"));
        verify(notice.text.includes("APP-101"));
        d.setPick("status", "theirs");
        verify(!d.sendsStatus && !notice.visible);
        compare(apply.text, I18n.t("conflict.apply"));
        d.setPick("status", "mine");
        d.task = Object.assign({}, t, { ticket: Object.assign({}, t.ticket, { outOfScope: true }) });
        verify(!d.sendsStatus && notice.visible);
        compare(apply.text, I18n.t("conflict.apply"));
        compare(notice.text, I18n.t("conflict.heldStatus").arg(d._tracker) + " " + I18n.t("ticket.lockOutside"));
        d.task = Object.assign({}, t, {ticket:Object.assign({}, t.ticket, {gone:true})});
        verify(!d.sendsStatus && notice.visible);
        compare(notice.text, I18n.t("conflict.heldStatus").arg(d._tracker) + " " + I18n.t("taskcard.gone.tip"));
        verify(d.comparison(t) !== d.comparison(d.task));
        d.close();
    }

    function test_bulk_choices_wait_for_apply_and_long_bodies_can_be_compared() {
        const dlg = createTemporaryQmlObject('import TodoCpp; SyncConflictDialog {}', host);
        const t = conflictTask();
        dlg.width = Theme.px(318);
        dlg.height = Theme.px(414);
        const prefix = "A description with the same prefix. ".repeat(100);
        t.desc = prefix + "local";
        t.ticket.remoteBody = prefix + "remote";
        t.ticket.conflicts = ["title", "body"];
        dlg.showFor(t);
        tryCompare(dlg, "opened", true);
        waitForRendering(dlg.contentItem);
        const local = findChild(dlg.contentItem, "sync-conflict-mine-body");
        const remote = findChild(dlg.contentItem, "sync-conflict-theirs-body");
        mouseClick(findChild(dlg.contentItem, "sync-conflict-all-theirs"));
        compare(dlg.pickOf("body"), "theirs");
        compare(dlg.pickOf("title"), "theirs");
        verify(dlg.opened);
        mouseClick(findChild(dlg.contentItem, "sync-conflict-details"));
        tryVerify(() => dlg.expanded && local.text.endsWith("local") && remote.text.endsWith("remote"));
        const scroll = findChild(dlg.contentItem, "sync-conflict-table");
        tryVerify(() => scroll.activeFocus && scroll.contentHeight > scroll.height);
        tryVerify(() => local.mapToItem(scroll, 0, 0).y >= -1
                          && local.mapToItem(scroll, 0, 0).y < scroll.height / 2);
        const before = scroll.contentY;
        keyClick(Qt.Key_PageDown);
        verify(scroll.contentY > before);
        keyClick(Qt.Key_End);
        tryVerify(() => scroll.contentY + scroll.height >= scroll.contentHeight - 1);
        keyClick(Qt.Key_Home);
        tryVerify(() => scroll.contentY <= 1);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !dlg.expanded && dlg.opened);
        verify(dlg.comparison(t) !== dlg.comparison(Object.assign({}, t, { desc: t.desc + "!" })));
        keyClick(Qt.Key_Escape);
        tryVerify(() => !dlg.visible);
    }

    function test_recovery_includes_contact_only_history_and_preserves_folder_names() {
        const dlg = createTemporaryQmlObject('import TodoCpp; DamagedFileDialog {}', host);
        const old = { name: "history", at: "2020-06-08T10:00:00", tasks: 0, notes: 0, docs: 0, events: -1 };
        verify(!dlg.usable(old));
        verify(dlg.usable(Object.assign({}, old, { people: 1 })));
        verify(dlg.usable(Object.assign({}, old, { events: 1 })));
        compare(dlg.folderUrl("/tmp/work #1"), "file:///tmp/work%20%231");
        compare(dlg.folderUrl("C:/A #2"), "file:///C:/A%20%232");
        compare(dlg.folderUrl("//server/path"), "file://server/path");
    }

    function test_startup_recovery_keeps_data_first_and_confirms_older_snapshots() {
        const d = createTemporaryQmlObject('import TodoCpp; DamagedFileDialog {}', host);
        d.args = ["state-corrupt.json"];
        d.snapshots = Array.from({ length: 14 }, (_, i) =>
            ({ name: "history-" + i, at: "2020-06-08T10:00:00", tasks: i + 1, notes: 0 }));
        d.open();
        tryCompare(d, "opened", true);
        const choices = findChild(d.contentItem, "damaged-file-choices");
        const list = findChild(d.contentItem, "damaged-file-options");
        tryCompare(choices, "activeFocus", true);
        compare(d.picked, 0);
        verify(!d.optionAt(d.picked).name);
        compare(list.count, 15);
        keyClick(Qt.Key_End);
        tryCompare(d, "picked", 14);
        tryVerify(() => list.currentItem && list.currentItem.option.name === "history-13");
        tryVerify(() => list.currentItem.y < list.contentY + list.height);
        keyClick(Qt.Key_Return);
        const confirm = findChild(d, "damaged-file-confirm");
        tryCompare(confirm, "opened", true);
        tryCompare(findChild(confirm.contentItem, "damaged-file-cancel"), "activeFocus", true);
        compare(d.restoreTicket, 0);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !confirm.visible && d.opened && choices.activeFocus);
        compare(d.restoreTicket, 0);
        keyClick(Qt.Key_Home);
        compare(d.picked, 0);
        keyClick(Qt.Key_Return);
        tryCompare(d, "visible", false);
    }

    function test_long_storage_error_keeps_save_copy_reachable() {
        const banner = createTemporaryQmlObject("import TodoCpp; StorageBanner { width: 650; height: implicitHeight }", host);
        banner.state_ = "writeFailed";
        banner.reason = "PathWithoutSeparators".repeat(12);
        const copy = findChild(banner, "storage-banner-copy");
        const title = findChild(banner, "storage-banner-title");
        tryVerify(() => copy.visible && copy.width > 0 && title.height > 0);
        waitForPolish(banner);
        verify(title.paintedWidth <= title.width + 2);
        verify(copy.mapToItem(banner, copy.width, copy.height).x <= banner.width);
        verify(copy.mapToItem(banner, copy.width, copy.height).y <= banner.height);
    }

    // ── R2-035/036: the strip and the first load ──
    function test_strip_says_each_problem_with_one_action() {
        const strip = createTemporaryQmlObject('import TodoCpp; TrackerStrip { width: 800 }', host);
        strip.sources = [
            { id: "github", name: "GitHub", failing: true, kind: "auth", failedAt: "12:10", failedAtMs: 1, offline: false },
            { id: "jira", name: "Jira", failing: true, kind: "rateLimited", failedAt: "16:00", failedAtMs: 2, offline: false },
            { id: "gitlab", name: "GitLab", failing: false, kind: "", offline: true, waiting: 2 },
            { id: "linear", name: "Linear", failing: false, kind: "", offline: false, inFlight: true, everOk: false }
        ];
        compare(strip.rows.length, 3);
        compare(strip.rows[0].fact, I18n.t("trk.strip.auth").arg("GitHub").arg("12:10"));
        compare(strip.rows[0].actionText, I18n.t("trk.strip.signIn"));
        compare(strip.rows[1].actionText, I18n.t("trk.strip.retryNow"));
        compare(strip.rows[2].fact, I18n.t("trk.strip.offline"));
        verify(strip.rows[2].more.indexOf("2") >= 0, "the waiting changes are not counted");
        compare(strip.firstLoads.length, 1);
        let asked = "";
        strip.signInRequested.connect(function (id) { asked = id; });
        strip.act(strip.rows[0]);
        compare(asked, "github");
        // × puts a line away until the failure changes.
        strip.hide(strip.rows[0].key);
        compare(strip.rows.length, 2);
        verify(strip.visible);
    }

    // ── 2026-10-21: a feature paused after failing — one line, two answers ──
    function test_paused_feature_line_and_its_two_buttons() {
        const strip = createTemporaryQmlObject('import TodoCpp; TrackerStrip { width: 860 }', host);
        strip.sources = [];
        strip.paused = [
            { id: "codeowners", feature: "codeowners", nameArg: "", kind: "errors", status: 500,
              host: "gitlab.company.ru", count: 6, since: "15:23", hidden: false },
            { id: "sync:jira", feature: "sync", nameArg: "Jira", kind: "noAccess", status: 401,
              host: "jira.company.ru", count: 3, since: "09:10", hidden: false },
            { id: "mrThreads", feature: "mrThreads", nameArg: "", kind: "errors", status: 0,
              host: "", count: 5, since: "08:00", hidden: true }
        ];
        compare(strip.rows.length, 2, "a hidden line stays away");
        compare(strip.rows[0].fact, I18n.t("pause.errorStatus").arg(I18n.t("pause.name.codeowners")).arg("gitlab.company.ru")
                                    .arg(500).arg("15:23").arg(I18n.count(6, "pause.times")));
        compare(strip.rows[0].more, I18n.t("pause.stopped"));
        compare(strip.rows[1].fact, I18n.t("pause.noAccess").arg(I18n.t("pause.name.sync").arg("Jira")).arg("jira.company.ru")
                                    .arg(401).arg("09:10").arg(I18n.count(3, "pause.times")));
        compare(strip.rows[1].more, I18n.t("pause.stoppedNoAccess"));
        if (I18n.lang === "ru")
            compare(strip.rows[0].fact, "CODEOWNERS: gitlab.company.ru отвечает ошибкой 500 с 15:23 (6 раз).");
        // A tracker's own failing line gives way to its paused line.
        strip.sources = [ { id: "jira", name: "Jira", failing: true, kind: "auth", failedAt: "09:10", failedAtMs: 3, offline: false } ];
        compare(strip.rows.length, 2);

        // The CODEOWNERS line's own two answers.
        const row = findChild(strip, "tracker-strip-row-0");
        verify(row);
        const retry = findChild(row, "tracker-strip-action");
        const off = findChild(row, "tracker-strip-action2");
        verify(retry && off);
        compare(retry.text, I18n.t("pause.retry"));
        compare(off.text, I18n.t("pause.off"));
        verify(off.visible);
        // Laid out (the layout polishes on the next frame)…
        const row1 = findChild(strip, "tracker-strip-row-1");
        tryVerify(function () { return row1.y > row.y && off.mapToItem(row, 0, 0).x > retry.mapToItem(row, 0, 0).x; });
        // …both answers stay on the line, inside the window, however long the fact.
        verify(off.mapToItem(host, off.width, 0).x <= host.width, "switch-off is pushed off the line");
        let retried = "", switched = "";
        strip.featureRetried.connect(function (id) { retried = id; });
        strip.featureSwitchedOff.connect(function (id) { switched = id; });
        mouseClick(retry);
        compare(retried, "codeowners");
        // "Switch off" writes the feature's own setting, nothing else.
        mouseClick(off);
        compare(switched, "codeowners");
        const settings = JSON.parse(AppController.appSettingsJson);
        compare((settings.git || {}).codeOwners, false);
        // The test profile outlives the run: put the switch back.
        settings.git.codeOwners = true;
        AppController.appSettingsJson = JSON.stringify(settings);
    }

    // ── R2-048: the indicator in words ──
    function test_sync_indicator_words() {
        const ps = createTemporaryQmlObject('import TodoCpp; ProfileSwitcher { width: 180; height: 28; syncing: false }', host);
        ps.sources = [];
        compare(ps.syncState, "none");
        ps.sources = [{ id: "jira", name: "Jira", failing: false, offline: false, lastOk: "2 min ago", items: 41 }];
        compare(ps.syncState, "synced");
        compare(ps.syncWord, "");
        ps.sources = [{ id: "jira", name: "Jira", failing: true, kind: "auth", offline: false }];
        compare(ps.syncState, "error");
        compare(ps.syncWord, I18n.count(1, "sync.ind.errors"));
        ps.sources = [{ id: "jira", name: "Jira", failing: false, offline: true }];
        compare(ps.syncState, "offline");
        compare(ps.syncWord, I18n.t("sync.ind.offline"));
        let asked = 0;
        ps.syncStatusRequested.connect(function () { asked++; });
        mouseClick(findChild(ps, "sidebar-sync-dot"));
        compare(asked, 1);
    }

    function test_sync_popover_lists_sources() {
        const pop = createTemporaryQmlObject('import TodoCpp; SyncPopover { }', host);
        pop.sources = [
            { id: "jira", name: "Jira", failing: false, offline: false, lastOk: "2 min ago", items: 41 },
            { id: "github", name: "GitHub", failing: true, kind: "auth", failedAt: "12:10", offline: false }
        ];
        verify(pop.rows.length >= 2);
        verify(pop.rows[0].detail.indexOf("41") >= 0);
        compare(pop.rows[1].action, "signIn");
        compare(pop.rows[1].detail, I18n.t("sync.src.authExpired").arg("12:10"));
    }

    // ── R2-052: the running timer in the sidebar ──
    function test_sidebar_shows_the_running_timer() {
        const id = mkTask("Обход ограничения попыток");
        const sb = createTemporaryQmlObject('import TodoCpp; Sidebar { width: 208; height: 600 }', host);
        const line = findChild(sb, "sidebar-timer");
        line.refresh();
        verify(!line.visible, "a timer line with no timer");
        AppController.startTaskTimer(id);
        line.refresh();
        verify(line.visible);
        compare(findChild(sb, "sidebar-timer-title").text, "Обход ограничения попыток");
        compare(findChild(sb, "sidebar-timer-clock").text, "0:00");
        let opened = "";
        sb.timerTaskRequested.connect(function (t) { opened = t; });
        mouseClick(findChild(sb, "sidebar-timer-open"));
        compare(opened, id);
        mouseClick(findChild(sb, "sidebar-timer-pause"));
        line.refresh();
        verify(!line.visible, "pause did not stop the timer");
    }

    // ── R2-053: the update line ──
    function test_update_line_at_the_bottom() {
        const sb = createTemporaryQmlObject('import TodoCpp; Sidebar { width: 208; height: 600 }', host);
        const line = findChild(sb, "sidebar-update");
        verify(!line.visible);
        sb.updateVersion = "0.8.2";
        verify(line.visible);
        const version = findChild(sb, "sidebar-update-text");
        const action = findChild(sb, "sidebar-update-action");
        verify(version.text.includes("0.8.2"));
        verify(!findChild(sb, "sidebar-update-notes").enabled);
        compare(action.text, I18n.t("update.line.download"));
        for (const w of [160, 208, 264]) {
            sb.width = w;
            tryVerify(() => Math.abs(sb.width - w) < 1 && action.width > 0 && version.width > 0
                && action.mapToItem(line, action.width, 0).x <= line.width
                && !version.truncated && action.paintedWidth <= action.width + 1, 1500);
        }
    }

    // ── R2-054: what's new, once ──
    function test_whats_new_is_shown_once_after_an_update() {
        compare(WhatsNew.lineOf("v1.2.3"), "");
        compare(WhatsNew.lineOf("0.14.1"), "0.14");
        for (const old of ["0.8.1", "0.9.2", "0.10.0", "0.11.0", "0.12.2", "0.13.10"]) {
            compare(WhatsNew.lineOf(old), old.slice(0, old.lastIndexOf(".")));
            compare(WhatsNew.forVersion(old), null);
        }
        const current = WhatsNew.forVersion(AppController.appVersion);
        compare(current, WhatsNew.forVersion("0.14.1"));
        verify(current !== null && current.sections.length > 0);
        verify(current.sections.some(section => section.body.en.includes("Orchid") && section.body.ru.includes("Orchid")));
        const dlg = createTemporaryQmlObject('import TodoCpp; WhatsNewDialog { }', host);
        // The release's date and time beside the version (dogfood 2026-10-23 #13):
        // at least the build's own time is always known.
        verify(findChild(dlg, "whats-new-released").text.length > 0, "no release date in What's new");
        // This profile ran this line already: nothing by itself.
        verify(!AppController.whatsNewDue);
        verify(!dlg.showIfUpdated());
        verify(!dlg.visible);
        // Settings → About still opens it.
        if (dlg.available) {
            verify(dlg.showNow());
            tryCompare(dlg, "opened", true);
            const scroll = findChild(dlg.contentItem, "whats-new-scroll");
            if (scroll.contentHeight > scroll.height) {
                keyClick(Qt.Key_End);
                tryVerify(() => scroll.contentY > 0);
                keyClick(Qt.Key_Home);
                tryCompare(scroll, "contentY", 0);
            }
            mouseClick(findChild(dlg.contentItem, "whats-new-ok"));
            tryCompare(dlg, "visible", false);
        }
    }

    // a-28 / a-29: the main button is filled in bold and outlined in quiet —
    // "Понятно" (N-Ntf-OS), "Открыть issue" (N-Err-Storage), "Создать
    // колонку «Готово»" (X-Err-Empty, which was filled in quiet too).
    function test_main_buttons_are_filled_in_bold_only() {
        const wn = createTemporaryQmlObject('import TodoCpp; WhatsNewDialog { }', host);
        const ri = createTemporaryQmlObject('import TodoCpp; ReportIssueDialog { }', host);
        const dc = createTemporaryQmlObject('import TodoCpp; DoneColumnDialog { }', host);
        const buttons = [findChild(wn.contentItem, "whats-new-ok"),
                         findChild(ri.contentItem, "report-issue-open"),
                         dc.buttons[0]];
        compare(dc.buttons[0].objectName, "done-column-create");
        for (const b of buttons) verify(b !== null && b.primary);
        Style.apply("bold");
        for (const b of buttons) verify(b.solid, b.objectName + " is outlined in bold");
        Style.apply("quiet");
        for (const b of buttons) verify(!b.solid, b.objectName + " is filled in quiet");
    }

    // ── R2-040: the report form shows what goes in ──
    function test_report_form_preview_follows_the_boxes() {
        const dlg = createTemporaryQmlObject('import TodoCpp; ReportIssueDialog { }', host);
        dlg.showNow();
        tryCompare(dlg, "opened", true);
        verify(!dlg.withDiagnostics);
        compare(dlg.preview, "");
        const user = findChild(dlg.contentItem, "report-issue-preview");
        const confirm = findChild(dlg.contentItem, "report-issue-open");
        const include = findChild(dlg.contentItem, "report-issue-diag");
        const diag = findChild(dlg.contentItem, "report-issue-log");
        tryCompare(user, "activeFocus", true);
        verify(!dlg.readDiagnostics);
        user.text = "C++ & % прохождение";
        compare(dlg.preview, user.text);
        mouseClick(include);
        tryVerify(() => dlg.preview.indexOf(AppController.appVersion) >= 0);
        diag.text = "Edited line";
        compare(dlg.preview, user.text + "\n\nEdited line");
        mouseClick(include);
        compare(dlg.preview, user.text);
        mouseClick(include);
        compare(dlg.preview, user.text + "\n\nEdited line");
        diag.text = "я".repeat(512);
        verify(!confirm.enabled && !dlg.fits);
        verify(findChild(dlg.contentItem, "report-issue-copy").enabled);
        dlg.close();
        tryCompare(dlg, "visible", false);
        dlg.showNow();
        tryCompare(dlg, "opened", true);
        verify(!dlg.withDiagnostics);
        compare(dlg.preview, "C++ & % прохождение");
        compare(diag.text, "");
        verify(confirm.enabled);
        dlg.close();
    }

    function test_report_protects_edits_and_isolates_the_message_by_profile() {
        const owner = AppController.activeProfileId;
        const other = AppController.createProfile("Report probe", "");
        const dlg = createTemporaryQmlObject('import TodoCpp; ReportIssueDialog {}', host);
        try {
            AppController.activeProfileId = owner;
            dlg.showNow();
            tryCompare(dlg, "opened", true);
            const user = findChild(dlg.contentItem, "report-issue-preview");
            verify(!findChild(dlg.contentItem, "report-issue-titles"));
            verify(!findChild(dlg.contentItem, "report-issue-task-list"));
            const include = findChild(dlg.contentItem, "report-issue-diag");
            const details = findChild(dlg.contentItem, "report-issue-log");
            const discard = findChild(dlg, "report-extras-discard");
            verify(!findChild(dlg.contentItem, "report-issue-open").enabled);
            user.text = "Local draft";
            include.toggled();
            details.text = "Edited diagnostics";
            details.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Escape);
            tryCompare(discard, "opened", true);
            keyClick(Qt.Key_Escape);
            tryCompare(discard, "visible", false);
            verify(dlg.opened && dlg.withDiagnostics);
            compare(details.text, "Edited diagnostics");
            verify(dlg.dismissTop());
            tryCompare(discard, "opened", true);
            findChild(discard.contentItem, "report-extra-discard-button").clicked();
            tryCompare(dlg, "visible", false);
            AppController.activeProfileId = other;
            dlg.showNow();
            tryCompare(dlg, "opened", true);
            compare(dlg.preview, "");
            user.text = "Second profile";
            AppController.activeProfileId = owner;
            tryCompare(dlg, "visible", false);
            dlg.showNow();
            tryCompare(dlg, "opened", true);
            compare(dlg.preview, "Local draft");
            compare(details.text, "");
            verify(!dlg.withDiagnostics);
        } finally {
            dlg.close();
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
        }
    }

    function test_strings_exist_in_both_languages() {
        const keys = ["conflict.title", "conflict.apply", "tracker.notMine.body", "taskcard.mark.waiting",
                      "trk.strip.auth", "trk.first.title", "storage.strip.title", "storage.damaged.title",
                      "keychain.title", "report.title", "sync.ind.offline", "update.line.ready", "whatsnew.title"];
        for (const k of keys) {
            verify(I18n.dict.en[k] !== undefined, k + " missing in en");
            verify(I18n.dict.ru[k] !== undefined, k + " missing in ru");
        }
    }

    Component {
        id: sentryApi
        QtObject {
            property string activeProfileId: "work"
            property var pausedFeatures: []
            property var appSettings: ({integrations:{sentry:{connected:true}}})
            property int mrRevision: 0
            property string address: "web|payments|trace-2"
            property bool allowed: true
            property bool loading: false
            property string route: ""
            property int reads: 0
            signal sentryEventReady(string taskId, string targetKey, var event, string error)
            signal activeProfileChanged()
            function sentryTarget(id) {
                return {key:address,enabled:allowed,busy:loading,project:"payments-checkout",shortId:"CHECKOUT-42",
                    count:128,users:0,seen:"2026-12-29T12:15:40Z"};
            }
            function fetchSentryEvent(id,key) { ++reads; loading=true; ++mrRevision; }
            function trackerSettingsRequested(provider,row) { route=provider+"|"+row; }
            function answer(event,error) {
                loading=false;
                ++mrRevision;
                sentryEventReady("ticket",address,event,error);
            }
        }
    }
    function test_sentry_retains_the_checked_event_on_failure_and_rechecks_scope() {
        const panel = createTemporaryQmlObject("import TodoCpp; SentryEventPanel { width: 290 }", host);
        const api = createTemporaryObject(sentryApi, host);
        panel.api = api;
        panel.taskId = "ticket";
        const decisions = [];
        panel.recordDecision.connect((key, note) => decisions.push({key, note}));
        compare(api.reads, 0);
        api.sentryEventReady("ticket", api.address, {eventId:"previous-window"}, "");
        verify(!panel.incident.eventId);
        panel.read();
        panel.read();
        compare(api.reads, 1);
        api.sentryEventReady("ticket", "other", {eventId:"wrong"}, "");
        verify(!panel.incident.eventId);
        api.answer({eventId:"event-1",type:"TimeoutError",release:"checkout@1",environment:"live",
                    checked:"2026-12-29T12:15:40Z",frames:["one","two","three","four"]}, "");
        const trace = findChild(panel, "sentry-frames");
        compare(trace.text, "one\ntwo\nthree");
        findChild(panel, "sentry-frames-toggle").clicked();
        compare(trace.text, "one\ntwo\nthree\nfour");
        const decision = findChild(panel, "sentry-decision");
        decision.currentIndex = 1;
        panel.read();
        panel.record();
        compare(decisions.length, 0);
        api.answer({}, "VPN");
        compare(panel.failure, "VPN");
        verify(panel.expanded);
        compare(decision.currentIndex, 1);
        panel.record();
        compare(decisions.length, 1);
        verify(decisions[0].note.includes("event-1") && decisions[0].note.includes("checkout@1"));
        compare(decision.currentIndex, 0);
        decision.currentIndex = 3;
        api.address = "second-project";
        ++api.mrRevision;
        panel.record();
        compare(decisions.length, 1);
        compare(decision.currentIndex, 0);
        verify(!panel.incident.eventId);
        api.allowed = false;
        ++api.mrRevision;
        panel.read();
        compare(api.reads, 2);
        const settings = findChild(panel, "sentry-settings");
        tryVerify(() => settings.activeFocus);
        settings.clicked();
        compare(api.route, "sentry|int-card-sentry");
        api.allowed = true;
        ++api.mrRevision;
        tryVerify(() => findChild(panel, "sentry-read-event").activeFocus);
    }

    function test_sync_actions_follow_focus_and_calendar_kinds() {
        const pop = createTemporaryQmlObject("import TodoCpp; SyncPopover {}", host);
        const anchor = createTemporaryQmlObject("import QtQuick; Item { x:820; y:660; width:76; height:36 }", host);
        pop.sources = [
            {id:"jira",name:"Jira",failing:true,kind:"auth",inFlight:true},
            {id:"gitlab",name:"GitLab",failing:true,kind:"auth",enabled:false},
            {id:"github",name:"GitHub",failing:true,kind:"auth",elsewhere:true,profileName:"Other"}
        ];
        pop.paused = [];
        const calendars = [
            {id:"cal",name:"Team",kind:"caldav",busy:true},
            {id:"office",name:"Office",kind:"outlook"},
            {id:"ical",name:"Personal",kind:"link"}
        ];
        for (let n=0; n<28; ++n)
            calendars.push({id:"work-"+n,kind:"link",name:"Corporate calendar "+n,error:"VPN unavailable".repeat(4)});
        pop.calendars = calendars;
        compare(pop.rows[0].state, "syncing");
        compare(pop.rows[0].action, "");
        compare(pop.rows[1].action, "enable");
        compare(pop.rows[2].action, "profile");
        verify(pop.rows[3].detail.includes("CalDAV"));
        verify(pop.rows[4].detail.includes("Outlook"));
        verify(pop.rows[5].detail.includes("ICS"));
        pop.openAt(anchor);
        tryCompare(pop, "opened", true);
        const scroll = findChild(pop, "sync-popover-scroll");
        const footer = findChild(pop, "sync-popover-all");
        tryVerify(() => scroll.contentHeight > scroll.height && scroll.height > 0);
        const currentAction = () => pop.rows.findIndex((row, i) => pop.entryAt(i).link.activeFocus);
        pop.entryAt(1).link.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => currentAction() > 5 && scroll.contentY > 0);
        const page = currentAction();
        keyClick(Qt.Key_Down);
        tryVerify(() => currentAction() === page + 1);
        keyClick(Qt.Key_Home);
        tryVerify(() => currentAction() === 1);
        const last = pop.entryAt(pop.rows.length - 1).link;
        verify(last && last.visible);
        keyClick(Qt.Key_End);
        tryVerify(() => last.activeFocus);
        tryVerify(() => scroll.contentY > 0);
        const y = last.mapToItem(scroll, 0, 0).y;
        verify(y >= 0 && y + last.height <= scroll.height + 1);
        verify(footer.mapToItem(host,0,footer.height).y <= host.height);
        keyClick(Qt.Key_Escape);
        tryCompare(pop, "visible", false);
    }

    function test_calendar_popover_dates_last_success_after_failure() {
        const pop = createTemporaryQmlObject("import TodoCpp; SyncPopover {}", host);
        const at = "2024-09-10T09:00:00Z";
        const stamp = I18n.fmtDateTime(new Date(at), "dayMonthYear");
        pop.sources = [];
        pop.calendars = [
            {id:"past",kind:"caldav",lastSync:at,error:"Offline"},
            {id:"bad",kind:"link",lastSync:"invalid"},
            {id:"cached",kind:"link",lastSync:at,cached:true}
        ];
        compare(pop.rows[0].state, "error");
        verify(pop.rows[0].detail.includes("Offline"));
        verify(pop.rows[0].detail.includes(I18n.t("sync.src.saved").arg(stamp)));
        compare(pop.rows[1].state, "never");
        verify(pop.rows[1].detail.includes(I18n.t("sync.src.never")));
        verify(pop.rows[2].detail.includes(I18n.t("sync.src.saved").arg(stamp)));
    }

    function test_calendar_only_profiles_and_other_accounts() {
        const ps = createTemporaryQmlObject("import TodoCpp; ProfileSwitcher {}", host);
        ps.sources = [{id:"jira",name:"Jira",elsewhere:true,failing:true,kind:"auth"}];
        ps.calendars = [];
        compare(ps._errors, 0);
        ps.sources = [];
        ps.calendars = [{id:"team",kind:"caldav",error:"VPN failed"}];
        compare(ps.syncState, "error");
        ps.calendars = [{id:"team",kind:"caldav",lastSync:"2026-12-29T10:20:00Z"}];
        compare(ps.syncState, "synced");
    }

    function test_tracker_strip_leaves_space_for_work_and_excludes_other_profiles() {
        const strip = createTemporaryQmlObject('import TodoCpp; TrackerStrip { width: 306 }', host);
        strip.paused = [{id:"sync:jira",feature:"sync",nameArg:"Jira",kind:"noAccess",status:403,host:"jira.example.test",count:2,since:"11:20"}];
        strip.sources = [
            {id:"jira",name:"Jira",elsewhere:true,failing:true,kind:"auth"},
            {id:"gitlab",name:"GitLab",enabled:false,failing:true,kind:"network"},
            {id:"sentry",name:"Sentry",inFlight:true,everOk:false}
        ];
        compare(strip.rows.length, 0);
        compare(strip.firstLoads.length, 1);
        strip.paused = [
            {id:"codeowners",feature:"codeowners",kind:"errors",status:500,host:"git.development.example.test",count:6,since:"15:23"},
            {id:"mrThreads",feature:"mrThreads",kind:"errors",status:503,host:"git.another.example.test",count:8,since:"11:30"}
        ];
        tryVerify(() => strip.contentHeight > strip.height && strip.height > 0);
        verify(strip.height < host.height / 3);
        const row = findChild(strip, "tracker-strip-row-1");
        const off = findChild(row, "tracker-strip-action2-open");
        off.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => strip.contentY > 0);
        const p = off.mapToItem(strip, 0, 0);
        verify(p.y >= 0 && p.y + off.height <= strip.height + 1);
        verify(p.x >= 0 && p.x + off.width <= strip.width + 1);
        strip.width = 812;
        tryVerify(() => off.mapToItem(strip, 0, 0).y >= 0
                  && off.mapToItem(strip, 0, off.height).y <= strip.height + 1);
        strip.width = 290;
        tryVerify(() => off.mapToItem(strip, 0, 0).y >= 0
                  && off.mapToItem(strip, 0, off.height).y <= strip.height + 1);
    }
}
