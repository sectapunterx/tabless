// The time machine dialog (APP-162, qml/TimeMachineDialog.qml): it opens,
// Esc closes it, the retention pills write settings.data, and a preview lists
// what was deleted since. Listing, comparing and restoring are AppController's
// and are tested in C++ (tests/test_time_machine.cpp).
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TimeMachineDialog"
    when: windowShown
    visible: true
    width: 1000
    height: 760

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""

    function init() {
        tc.savedSettings = AppController.appSettingsJson;
        AppController.appSettingsJson = "";
    }
    function cleanup() {
        AppController.appSettingsJson = tc.savedSettings;
    }

    function make() {
        const d = createTemporaryQmlObject('import TodoCpp; TimeMachineDialog {}', host);
        verify(d !== null);
        return d;
    }

    function test_opens_and_esc_closes() {
        const d = make();
        d.showNow();
        tryCompare(d, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "opened", false);
    }

    function test_close_abandons_a_pending_list_and_a_new_open_can_load_it() {
        const d = make();
        d.showNow();
        verify(d.listTicket > 0);
        d.close();
        tryVerify(() => !d.visible && !d.listTicket && !d.previewTicket);
        d.showNow();
        tryVerify(() => d.opened && d.listTicket === 0);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.visible);
    }

    function test_day_labels() {
        const d = make();
        const p2 = (n) => (n < 10 ? "0" : "") + n;
        const now = new Date();
        const iso = now.getFullYear() + "-" + p2(now.getMonth() + 1) + "-" + p2(now.getDate());
        compare(d.dayLabel(iso), I18n.t("tm.today"));
        const y = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
        compare(d.dayLabel(y.getFullYear() + "-" + p2(y.getMonth() + 1) + "-" + p2(y.getDate())), I18n.t("tm.yesterday"));
    }

    function test_git_recovery_point_names_its_origin_and_year() {
        const d = make();
        const text = d.rowText({day:"2020-07-14",time:"13:00",tag:"before-git-sync"});
        verify(text.includes("2020") && text.includes("13:00"), text);
        verify(text.includes(I18n.t("tm.tag.git")) && !text.includes("before-git-sync"), text);
        verify(I18n.t("tm.tag.git") !== "tm.tag.git");
    }

    function test_retention_pills_write_settings() {
        const d = make();
        d.showNow();
        tryCompare(d, "opened", true);
        compare(d.keepDays, 30);
        // Retention sits under the list, behind one quiet line (DG-121).
        const keep = findChild(d.contentItem, "time-machine-keep");
        mouseClick(keep);
        const menu = findChild(d.contentItem, "time-machine-keep-menu");
        verify(menu !== null);
        tryVerify(() => menu.opened);
        const days90 = menu.itemAt(2);
        compare(days90.objectName, "time-machine-days-90");
        days90.triggered();
        compare(JSON.parse(AppController.appSettingsJson).data.historyDays, 90);
        compare(d.keepDays, 90);
        menu.close();
        const cap = menu.itemAt(6);
        compare(cap.objectName, "time-machine-cap-500");
        cap.triggered();
        compare(JSON.parse(AppController.appSettingsJson).data.historyMaxMb, 500);
        d.close();
    }

    // The test owns the preview. Cancel the debounced read of the synthetic
    // filename so it cannot overwrite our data between painting and clicking.
    function openSnapshot(d, snapshot) {
        d.open();
        tryCompare(d, "opened", true);
        d.snapshots = [snapshot];
        tryVerify(() => d.current && d.current.name === snapshot.name);
        d.releasePreview();
        verify(!d.updating);
    }

    function test_link_selects_its_profile_instead_of_immediately_restoring() {
        const d = make();
        openSnapshot(d, { name: "test", day: "2026-10-05", time: "15:00", profiles: 2, tasks: 3, notes: 0 });
        d.preview = { ok: true, totals: { tasksRemoved: 2 }, matches: 2,
                      missing: [
                        { kind: "task", id: "APP-1", profileId: "work", profileName: "Work" },
                        { kind: "task", id: "APP-1", profileId: "home", profileName: "Home" }
                      ] };
        d.showTask("task-1");
        const list = findChild(d.contentItem, "time-machine-items");
        tryVerify(() => d.opened && d.detailsOpen && list.activeFocus && list.currentIndex === 1 && !!list.currentItem);
        compare(list.currentItem.info.profileId, "home");
        compare(list.currentItem.info.id, "APP-1");
        d.close();
    }

    function test_existing_record_requires_a_separate_confirmation() {
        const d = make();
        openSnapshot(d, { name: "test", day: "2026-11-05", time: "15:00", profiles: 1, tasks: 0, notes: 0 });
        d.preview = { ok: true, totals: { peopleChanged: 1 }, matches: 1,
                      changed: [{ kind: "person", id: "p", title: "Ada", profileId: "work",
                                  profileName: "Work", profileExists: true }] };
        findChild(d.contentItem, "time-machine-individual").showSearch();
        tryCompare(findChild(d.contentItem, "time-machine-item-search"), "activeFocus", true);
        keyClick(Qt.Key_Down);
        const list = findChild(d.contentItem, "time-machine-items");
        tryCompare(list, "activeFocus", true);
        keyClick(Qt.Key_Return);
        const confirm = findChild(d, "time-machine-confirm-record");
        tryCompare(confirm, "opened", true);
        tryCompare(findChild(confirm.contentItem, "time-machine-keep-record"), "activeFocus", true);
        verify(confirm.fact.includes("Ada") && confirm.fact.includes("Work"));
        keyClick(Qt.Key_Escape);
        tryVerify(() => !confirm.visible && d.opened && d.detailsOpen && list.activeFocus);
        d.close();
    }

    function test_preview_lists_what_was_deleted() {
        const d = make();
        openSnapshot(d, { name: "state-20261005-1400.json.z", day: "2026-10-05", time: "14:00", tag: "",
                          tasks: 3, notes: 1, docs: 0, profiles: 1, sizeKb: 4 });
        d.preview = { ok: true, totals: { tasksAdded: 0, tasksRemoved: 1, tasksChanged: 0 },
                      profiles: [{ id: "work", name: "Work", color: "", tasks: 3, notes: 1, docs: 0, existsNow: true }],
                      missing: [{ kind: "task", id: "APP-9", title: "Gone", profileId: "work", profileName: "Work",
                                  profileExists: true }],
                      changed: [] };
        // The diff names the task that would come back, as a link.
        tryVerify(() => { const v = findChild(d.contentItem, "time-machine-diff-value-0"); return v && v.text.indexOf("APP-9") >= 0; });
        verify(findChild(d.contentItem, "time-machine-copy") !== null);
        verify(findChild(d.contentItem, "time-machine-reveal") !== null);
        verify(findChild(d.contentItem, "time-machine-snap-0") !== null);
        d.close();
    }

    function test_links_distinguish_identical_ids_and_escape_disarms_restore() {
        const d = make();
        openSnapshot(d, { name: "test", day: "2026-10-05", time: "15:00", profiles: 2, tasks: 3, notes: 0 });
        d.preview = { ok: true, totals: { tasksRemoved: 3 }, profiles: [{ id: "a" }, { id: "b" }],
                      missing: [
                        { kind: "task", id: "APP-1", profileId: "a", profileName: "Work" },
                        { kind: "task", id: "APP-1", profileId: "b", profileName: "Private" },
                        { kind: "task", id: "q&<x>", profileId: "c", profileExists: false }
                      ] };
        tryVerify(() => d.tasksText().includes("Private") && d.tasksText().includes("Work"));
        verify(d.tasksText().includes("q&amp;&lt;x>"));
        compare(d.taskForLink("task-0").profileId, "a");
        compare(d.taskForLink("task-1").profileId, "b");
        compare(d.taskForLink("task-2"), null);
        compare(d.taskForLink("APP-1"), null);
        d.openAsCopy("");
        verify(d.opened);
        const restore = findChild(d.contentItem, "time-machine-restore-all");
        restore.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => restore.armed);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !restore.armed && d.opened);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.opened);
    }

    function test_narrow_recovery_keeps_names_and_actions_separate() {
        const d = make();
        d.width = Theme.px(318);
        d.height = Theme.px(414);
        openSnapshot(d, { name: "test", day: "2026-11-05", time: "15:00", profiles: 1, tasks: 2, notes: 0 });
        const task = { kind: "task", id: "APP-7", title: "Retry notification after a connection failure",
                       profileId: "work", profileName: "Local work and integration tests", profileExists: false };
        d.preview = { ok: true, totals: { tasksRemoved: 2 }, matches: 2,
                      missing: [task, Object.assign({}, task, { id: "APP-8" })] };
        const preview = findChild(d.contentItem, "time-machine-preview");
        const search = findChild(d.contentItem, "time-machine-item-search");
        const list = findChild(d.contentItem, "time-machine-items");
        const restore = findChild(d.contentItem, "time-machine-restore-all");
        const snaps = findChild(d.contentItem, "time-machine-list");
        snaps.forceActiveFocus(Qt.TabFocusReason);
        keySequence(StandardKey.Find);
        tryVerify(() => d.detailsOpen && search.activeFocus);
        keyClick(Qt.Key_Down);
        tryVerify(() => list.activeFocus && list.currentItem && list.currentItem.height > 0);
        const title = findChild(list.currentItem, "time-machine-name-0");
        const copy = findChild(list.currentItem, "time-machine-copy-profile-0");
        // The delegate can take focus before the stacked ScrollView gets its
        // first non-zero viewport. Check the actual laid-out row.
        tryVerify(() => preview.availableWidth > 0 && list.width > preview.availableWidth * .8);
        waitForPolish(copy.parent);
        tryVerify(() => title && copy && title.width > list.width * .6 && copy.visible);
        verify(title.mapToItem(copy, 0, title.height).y <= 0);
        verify(copy.mapToItem(list, copy.width, 0).x <= list.width);
        keyClick(Qt.Key_End);
        tryCompare(list, "currentIndex", 1);
        keyClick(Qt.Key_Home);
        tryCompare(list, "currentIndex", 0);
        restore.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => restore.mapToItem(preview, 0, 0).y >= -1
                          && restore.mapToItem(preview, 0, restore.height).y <= preview.height + 1);
        const width = restore.width;
        keyClick(Qt.Key_Return);
        tryVerify(() => restore.armed);
        compare(restore.width, width);
        keyClick(Qt.Key_Escape);
        tryVerify(() => d.opened && d.detailsOpen && !restore.armed);
        keySequence(StandardKey.Find);
        tryVerify(() => search.activeFocus && search.mapToItem(preview, 0, 0).y >= -1);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.detailsOpen && d.opened);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.opened);
    }

    function test_people_and_event_preview_and_search_are_reachable() {
        const d = make();
        openSnapshot(d, { name: "test", day: "2026-11-05", time: "15:00", profiles: 1, tasks: 0, notes: 0 });
        d.preview = { ok: true, totals: { peopleChanged: 1, eventsRemoved: 2 }, matches: 1,
                      changed: [{ kind: "person", id: "p", title: "Ada", profileId: "work", profileName: "Work", profileExists: true }] };
        tryVerify(() => d.countText("people").indexOf("1") >= 0);
        verify(d.countText("events").indexOf("2") >= 0);
        const show = findChild(d.contentItem, "time-machine-individual");
        // The layout places this control under the timestamp.
        tryVerify(() => show && show.visible && show.y > 0 && show.width > 0 && show.height > 0);
        tryCompare(d, "opacity", 1);
        waitForPolish(show.parent);
        mouseClick(show);
        tryVerify(() => d.detailsOpen);
        const search = findChild(d.contentItem, "time-machine-item-search");
        tryVerify(() => search.activeFocus);
        keyClick(Qt.Key_Down);
        const list = findChild(d.contentItem, "time-machine-items");
        tryVerify(() => list.activeFocus);
        keyClick(Qt.Key_Escape);
        tryVerify(() => search.activeFocus);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.detailsOpen && d.visible);
        d.close();
    }

    // A5-12: each row says what a restore would change, and the list opens on
    // the newest snapshot that differs from now, not on "no changes".
    function test_counts_include_contacts_calendar_and_docs_but_allow_older_headers() {
        const d = make();
        d._now = {tasks: 33, people: 7, events: 3, docs: 2, profiles: 1, notes: 6};
        verify(!d._differs({tasks: 33, notes: 6, people: -1}));
        verify(d._differs({tasks: 33, notes: 6, people: 8}));
        verify(d._differs({tasks: 33, notes: 6, events: 0}));
        verify(d._differs({tasks: 33, notes: 6, docs: 4}));
        verify(d._differs({tasks: 33, notes: 6, profiles: 2}));
    }

    function test_rows_say_the_difference_from_now() {
        const d = make();
        d._now = { tasks: 360, notes: 4 };
        compare(d.deltaText({ tasks: 375, notes: 4 }), "+15");
        compare(d.deltaText({ tasks: 330, notes: 4 }), "−30");
        compare(d.deltaText({ tasks: 360, notes: 4 }), "");
        verify(!d._differs({ tasks: 360, notes: 4 }));
        verify(d._differs({ tasks: 360, notes: 5 }));
        // reload() counts what is there now, in every profile.
        let t = 0;
        for (const p of AppController.profiles) t += p.tasks || 0;
        compare(d._nowCounts().tasks, t);
    }
}

