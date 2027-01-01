// The task document where its meta column is folded away (0.9 acceptance,
// APP-221 B4): the tracker card is named by its key and says the tracker is
// not told; the notes that mention it still show; Tab reaches the body; a
// monthly rule keeps its day; a toast clears the bottom Done.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskDocumentNarrow"
    when: windowShown
    visible: true
    width: 1100
    height: 760

    // Narrower than the 820 px the meta column needs.
    Item { id: host; width: 700; height: 760 }
    property var made: []
    property string importedProfile: ""
    property string homeProfile: ""
    function cleanup() {
        host.height = tc.height;
        for (const id of tc.made) AppController.deleteTask(id);
        tc.made = [];
        if (tc.importedProfile.length > 0) {
            AppController.activeProfileId = tc.homeProfile;
            AppController.deleteProfile(tc.importedProfile);
            tc.importedProfile = "";
        }
        AppController.clearPendingUndo();
    }
    function mkTask(title, extra) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        for (const k in (extra || {})) d[k] = extra[k];
        AppController.saveTask(d);
        tc.made.push(d.id);
        return d.id;
    }
    function make() {
        const doc = createTemporaryQmlObject('import TodoCpp; TaskDocument { anchors.fill: parent }', host);
        verify(doc !== null);
        return doc;
    }
    // Use cleanup() on failures too. A failed geometry check must never leave
    // the next keyboard test on a synthetic board without the "prog" status.
    function trackImport() {
        const imported = AppController.activeProfileId;
        verify(imported !== tc.homeProfile, "the import did not open its profile");
        tc.importedProfile = imported;
    }
    // A Jira card, as a sync leaves it: id TL-…, key PLAT-101, writes off.
    function importTicket(branch) {
        tc.homeProfile = AppController.activeProfileId;
        const json = JSON.stringify({ profile: {
            id: "b4-narrow", name: "B4 narrow", color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }, { id: "done", name: "Done", color: "#888888" }],
            tasks: [{ id: "TL-2", title: "b4 narrow ticket", status: "todo", priority: "P2",
                      externalId: "PLAT-101", externalProvider: "jira", branch: branch || "",
                      externalUrl: "https://jira.example.invalid/browse/PLAT-101" }] } });
        AppController.importProfileFromJson(json, true);
        trackImport();
        const m = AppController.tasks;
        const rId = m.roleOf("id"), rTitle = m.roleOf("title");
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), rTitle) === "b4 narrow ticket") return m.data(m.index(i, 0), rId);
        fail("the ticket was not imported");
        return "";
    }

    // The closed status menu is still bound to the task. While a label
    // switches from one line to two, changing the font must not re-enter
    // QQuickText layout, even with no visible menu and no pointer input.
    function test_live_zoom_keeps_status_and_keyboard_target() {
        const original = AppController.appSettingsJson;
        const previous = AppController.language;
        const before = host.width;
        const cfg = JSON.parse(original);
        try {
            AppController.language = "ru";
            host.width = 1080;
            const id = mkTask("zoom on status", {status: "prog"});
            const doc = make();
            doc.open(id);
            const body = findChild(doc, "task-doc-body");
            body.focusEditor();
            tryVerify(() => body.editor.activeFocus);
            for (const value of [1, 1.5, 1.25, 0.9, 1]) {
                cfg.appearance = Object.assign({}, cfg.appearance, {uiScale: value});
                AppController.appSettingsJson = JSON.stringify(cfg);
                tryCompare(Theme, "scale", value);
                wait(25);
                compare(doc.taskId, id);
                compare(doc.task.status, "prog");
                verify(body.editor.activeFocus);
            }
            doc.close();
        } finally {
            host.width = before;
            AppController.appSettingsJson = original;
            AppController.language = previous;
        }
    }

    function test_live_debug_entry_stays_in_personal_notes_on_a_read_only_ticket() {
        const id = importTicket();
        const description = AppController.taskById(id).desc;
        AppController.setTaskLocalNotes(id, "seen");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-notes-editor");
        verify(!findChild(doc, "task-doc-body").visible);
        body.focusEditor();
        tryVerify(() => body.editor.activeFocus);
        body.editor.cursorPosition = body.editor.length;
        keyClick("1");
        verify(AppController.appendTaskDebugLog(id, "worker finished"));
        compare(body.editor.cursorPosition, 5);
        keyClick("2");
        doc.close();
        const saved = AppController.taskLocalNotes(id);
        verify(saved.startsWith("seen12\n\n## Debug Log"), saved);
        compare(saved.split("worker finished").length, 2);
        compare(AppController.taskById(id).desc, description);
        doc.open(id);
        compare(body.editor.text, saved);
        doc.close();
    }

    // A1-29, A3-10: the crumb reads PLAT-101, and the folded document still
    // says it is a Jira card whose changes stay here.
    function test_completion_is_distinct_from_closing_and_previews_unfinished_steps() {
        const id = mkTask("completion vs closing");
        AppController.addChecklistItems(id, "", "Review query\nCheck errors");
        compare(AppController.unfinishedSteps(id), 2);
        const doc = make();
        doc.open(id);
        const done = findChild(doc, "task-doc-done-bottom");
        const left = findChild(doc, "task-doc-remaining-bottom");
        compare(done.text, I18n.t("taskdoc.complete"));
        tryCompare(left, "visible", true);
        compare(left.label, I18n.count(2, "taskdoc.stepsLeft"));
        mouseClick(left);
        tryVerify(() => !!doc._plan._focusId);
        const prior = AppController.taskById(id).status;
        doc.close();
        compare(AppController.taskById(id).status, prior);
        doc.open(id);
        // Reopening first sets visible. The layout assigns the button
        // width on the following polish, before the first painted frame.
        tryVerify(() => done.visible && done.width > 0 && done.height > 0);
        mouseClick(done);
        tryCompare(doc, "_done", true);
        verify(!left.visible);
        compare(done.text, I18n.t("taskdoc.reopen"));
        AppController.undo();
        tryCompare(doc, "_done", false);
        tryCompare(left, "visible", true);
        compare(AppController.taskById(id).status, prior);
        doc.close();
    }

    function test_header_keeps_the_key_close_and_completion_inside_a_split_window() {
        const previous = AppController.language;
        const settings = AppController.appSettingsJson;
        const before = host.width;
        const cfg = JSON.parse(settings);
        const id = importTicket();
        const doc = make();
        try {
            doc.windowWidth = 420;
            doc.open(id);
            const saved = findChild(doc, "task-doc-saved");
            verify(!saved.visible, "opening is not a save operation");
            for (const language of ["en","ru"]) {
                AppController.language = language;
                for (const scale of [1,1.25,1.5]) {
                    cfg.appearance = Object.assign({}, cfg.appearance || {}, {uiScale:scale});
                    AppController.appSettingsJson = JSON.stringify(cfg);
                    for (const w of [420,487,565,700]) {
                        doc.windowWidth = w;
                        host.width = w - Theme.px(56);
                        waitForRendering(doc);
                        for (const name of ["task-doc-close","task-doc-crumb-id","task-doc-done-bottom","task-doc-title","task-doc-meta-line"]) {
                            const control = findChild(doc,name);
                            verify(control && control.visible && control.width > 0, name);
                            const left = control.mapToItem(doc,0,0).x;
                            const right = control.mapToItem(doc, control.width,0).x;
                            verify(left >= -1 && right <= doc.width+1, [language,scale,w,name,left,right,doc.width].join(" "));
                        }
                    }
                }
            }
        } finally {
            doc.close();
            host.width = before;
            AppController.language = previous;
            AppController.appSettingsJson = settings;
        }
    }

    function test_a_ticket_is_named_by_its_key_and_says_it_stays_local() {
        const id = importTicket();
        const doc = make();
        doc.open(id);
        verify(!findChild(doc, "task-doc-side").visible, "the meta column should be folded at 700 px");
        compare(findChild(doc, "task-doc-crumb-id").text, "PLAT-101");
        const action = findChild(doc, "task-doc-done-bottom");
        compare(action.text, I18n.t("taskdoc.completeHere"));
        verify(action.text.includes("Tabless"), action.text);
        const before = AppController.taskById(id).ticket.remoteStatus;
        doc.toggleCompletion();
        tryCompare(action, "text", I18n.t("taskdoc.reopenHere"));
        compare(AppController.taskById(id).ticket.remoteStatus, before);
        doc.toggleCompletion();
        tryCompare(action, "text", I18n.t("taskdoc.completeHere"));
        compare(AppController.taskById(id).ticket.remoteStatus, before);
        // No column: "Код, треды, история ▾" under the chips opens what it
        // holds, the tracker among it (Pick-Narrow).
        verify(findChild(doc, "task-doc-meta-line").visible, "no line of the properties while the column is gone");
        doc.toggleMeta();
        const tracker = findChild(doc, "task-doc-tracker");
        tryVerify(() => tracker.visible, 1000, "no tracker under the line");
        verify(tracker.text.indexOf("PLAT-101") >= 0, tracker.text);
        verify(findChild(doc, "task-doc-local-only").visible, "nothing says the tracker is not told");
        doc.close();
    }

    function test_folding_code_leaves_the_tracker_link_and_access_scope_available() {
        const original = AppController.appSettingsJson;
        const id = importTicket("fix/plat-101");
        const doc = make();
        try {
            doc.open(id);
            doc.toggleMeta();
            doc.openBlock("code");
            const code = findChild(doc, "task-block-body-code");
            tryVerify(() => code.visible);
            doc.toggleBlock("code");
            tryVerify(() => !code.visible);
            verify(findChild(doc, "task-doc-tracker").visible);
            verify(findChild(doc, "task-doc-all-fields").visible);
            verify(findChild(doc, "task-doc-local-only").visible);
        } finally {
            doc.close();
            AppController.appSettingsJson = original;
        }
    }

    // A4-14: Tab goes title → chips → body, not round the chips for ever.
    function test_tab_reaches_the_body() {
        const id = mkTask("b4 tab probe");
        const doc = make();
        doc.open(id);
        doc.focusTitle();
        const body = findChild(doc, "task-doc-body");
        let reached = false;
        for (let i = 0; i < 20 && !reached; i++) {
            keyClick(Qt.Key_Tab);
            wait(10);
            reached = body.editing;
        }
        verify(reached, "Tab never reached the body");
        doc.close();
    }

    // A2-22: every:month:1 reads "…1…", and the menu marks it.
    function test_a_monthly_rule_keeps_its_day() {
        const id = mkTask("b4 recur probe", { recurrence: "every:month:1" });
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-recurrence");
        verify(chip.value.indexOf("1") >= 0, chip.value);
        verify(doc._recurOptions.indexOf("every:month:1") >= 0, JSON.stringify(doc._recurOptions));
        verify(doc._recurOptions.some(r => /^every:(mon|tue|wed|thu|fri|sat|sun)$/.test(r)), "no weekday rule offered");
        doc.close();
    }

    // A2-34 / A1-30: with the bottom Done showing, a toast rises above it.
    function test_the_toast_clears_the_bottom_done() {
        const id = mkTask("b4 toast probe");
        const doc = make();
        doc.open(id);
        const done = findChild(doc, "task-doc-done-bottom");
        verify(done.visible);
        verify(doc.toastLift >= done.height, "lift " + doc.toastLift + " < " + done.height);
        doc.close();
        compare(doc.toastLift, 0);
    }

    // 0.9.4: a long ticket on a short panel (a 720p screen at 125 %). The
    // tracker text took its preferred height and the rest ran off the panel:
    // my notes, the comments and Done could not be reached. Since dogfood
    // 2026-10-23 a long text folds to its first lines in the one scroll, so
    // my notes and Done come right under it.
    function test_a_long_ticket_leaves_my_notes_and_done_on_a_short_panel_data() {
        return [ { tag: "480", h: 480 }, { tag: "560", h: 560 }, { tag: "760", h: 760 } ];
    }
    function test_a_long_ticket_leaves_my_notes_and_done_on_a_short_panel(d) {
        tc.homeProfile = AppController.activeProfileId;
        let desc = "";
        for (let i = 1; i <= 40; i++) desc += i + ". A long tracker line that wraps on a narrow panel, number " + i + "\n\n";
        AppController.importProfileFromJson(JSON.stringify({ profile: {
            id: "b4-long-" + d.tag, name: "B4 long " + d.tag, color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }, { id: "done", name: "Done", color: "#888888" }],
            tasks: [{ id: "TL-7", title: "long ticket " + d.tag, status: "todo", priority: "P2", desc: desc,
                      externalId: "PLAT-707", externalProvider: "jira",
                      externalUrl: "https://jira.example.invalid/browse/PLAT-707" }] } }), true);
        trackImport();
        const m = AppController.tasks;
        let id = "";
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), m.roleOf("title")) === "long ticket " + d.tag) id = m.data(m.index(i, 0), m.roleOf("id"));
        verify(id.length > 0, "the ticket was not imported");

        host.height = d.h;
        const doc = make();
        doc.open(id);
        const tracker = findChild(doc, "task-doc-tracker-body");
        const body = findChild(doc, "task-doc-notes-editor");
        const done = findChild(doc, "task-doc-done-bottom");
        tryVerify(() => tracker.height > 0 && tracker.parent.height > 0 && body.height > 0 && body.width > Theme.px(120), 2000);
        const bottom = (item) => item.mapToItem(doc, 0, item.height).y;
        verify(done.visible, "Done is folded away");
        verify(bottom(done) <= doc.height + 0.5, "Done ran off a " + d.h + " px panel: " + bottom(done));
        verify(body.height >= Theme.px(90), "my notes got " + body.height + " px at " + d.h);
        const shown = tracker.parent.height;   // the window it is folded into
        verify(shown <= doc.height * 0.62 + 0.5, "the tracker text took " + shown + " of " + doc.height);

        // It must be possible to type from the bottom of the empty card,
        // not just hit a one-line placeholder at the top.
        const scroll = findChild(doc, "task-doc-scroll");
        tryVerify(() => {
            doc._keepInView(body, 0, body.height);
            return body.mapToItem(scroll, 0, 0).y >= -0.5 && bottom(body) <= bottom(scroll) + 0.5;
        }, 2000, "my notes could not be brought into view");
        mouseClick(body, Math.floor(body.width / 2), Math.floor(body.height - Theme.spSm));
        tryVerify(() => body.editor.activeFocus, 1000, "the blank note area does not accept a click");
        doc.close();
    }

    // 0.9.4 owner: a long tracker text scrolled to its end shrank its box
    // and reopening kept it so. Now the text has no scroll of its own: the
    // task's one scroll reopens at its top, the text folded again.
    function test_a_scrolled_ticket_reopens_at_its_top() {
        tc.homeProfile = AppController.activeProfileId;
        let desc = "";
        for (let i = 1; i <= 400; i++) desc += i + ". A long tracker paragraph that wraps on the panel and goes on, number " + i + "\n\n";
        AppController.importProfileFromJson(JSON.stringify({ profile: {
            id: "b4-scroll", name: "B4 scroll", color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }],
            tasks: [{ id: "TL-8", title: "scrolled ticket", status: "todo", priority: "P2", desc: desc,
                      externalId: "PLAT-808", externalProvider: "jira",
                      externalUrl: "https://jira.example.invalid/browse/PLAT-808" }] } }), true);
        trackImport();
        const m = AppController.tasks;
        let id = "";
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), m.roleOf("title")) === "scrolled ticket") id = m.data(m.index(i, 0), m.roleOf("id"));
        verify(id.length > 0);
        host.height = 760;
        const doc = make();
        doc.open(id);
        const tracker = findChild(doc, "task-doc-tracker-body");
        const scroll = findChild(doc, "task-doc-scroll");
        tryVerify(() => tracker.height > Theme.px(100), 2000, "box " + tracker.height);
        verify(!findChild(tracker, "md-block-view").interactive, "the text scrolls inside itself");
        doc.descExpanded = true;
        tryVerify(() => scroll.contentHeight > scroll.height * 3, 2000);
        scroll.contentY = scroll.contentHeight - scroll.height;
        doc.close();
        doc.open(id);
        compare(scroll.contentY, 0, "reopened away from its top");
        verify(!doc.descExpanded, "reopened unfolded");
        doc.close();
    }
}
