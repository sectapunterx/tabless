// "Треды без ответа" in a merge request's document and a thread set aside
// (dogfood 2026-10-22 item 3): i, the middle button and the menu's
// "Игнорировать тред" take it out of every count; "1 в игноре · показать"
// lists it dimmed with "вернуть"; Undo brings it back; a new word in it
// brings it back by itself. Nothing is sent to the forge.
import QtQuick
import QtTest
import "qrc:/qt/qml/TodoCpp/qml/ReviewDiff.js" as Diff
import TodoCpp

TestCase {
    id: tc
    name: "TaskThreadsPanel"
    when: windowShown
    visible: true
    width: 520
    height: 700

    Item { id: host; anchors.fill: parent }

    readonly property string url: "https://gitlab.company.ru/tel/app/-/merge_requests/482"

    function init() { AppController.clearMrThreadsForTest(); }
    function cleanup() { AppController.clearMrThreadsForTest(); }

    function hoursAgo(h) { return new Date(Date.now() - h * 3600 * 1000).toISOString(); }
    // Two threads on my request: Ira answered me in a diff thread; Max
    // started a general one. `more`: Ira wrote again since.
    function threads(more) {
        const ira = [
            { id: 101, type: "DiffNote", body: "А если 429?", author: { username: "ira" }, created_at: tc.hoursAgo(6),
              system: false, resolvable: true, resolved: false, position: { new_path: "src/retry.cpp", new_line: 88 } },
            { id: 102, type: "DiffNote", body: "Проверю", author: { username: "fin" }, created_at: tc.hoursAgo(5),
              system: false, resolvable: true, resolved: false },
            { id: 103, type: "DiffNote", body: "Нужен Retry-After", author: { username: "ira" }, created_at: tc.hoursAgo(4),
              system: false, resolvable: true, resolved: false }];
        if (more) ira.push({ id: 104, type: "DiffNote", body: "Ну что?", author: { username: "ira" }, created_at: tc.hoursAgo(1),
                             system: false, resolvable: true, resolved: false });
        return JSON.stringify([
            { id: "d1", individual_note: false, notes: ira },
            { id: "d2", individual_note: false, notes: [
                { id: 201, type: "DiscussionNote", body: "Please consider merging develop", author: { username: "max" },
                  created_at: tc.hoursAgo(3), system: false, resolvable: true, resolved: false }] }]);
    }
    function setUp(more) {
        verify(AppController.setMrThreadsForTest("gitlab", tc.url, "Retry webhooks on 5xx", "fin", [], "fin", tc.threads(more)));
        const id = AppController.addMrTaskForTest(tc.url, "Retry webhooks on 5xx");
        const p = createTemporaryQmlObject('import TodoCpp; TaskThreadsPanel { width: 480 }', host);
        verify(p !== null);
        p.taskId = id;
        tryVerify(() => p.threads.length === 2, 1000, "both threads wait on me");
        return { panel: p, task: id };
    }
    function item(p, i) { return findChild(p, "task-thread-" + i); }
    function open(p, i) { return findChild(item(p, i), "task-thread-open"); }
    // A rebuilt list is laid out a moment later: click only then.
    function ready(p, i) {
        tryVerify(() => item(p, i) !== null && open(p, i) !== null && open(p, i).height > 0 && open(p, i).width > 0, 1000,
                  "thread " + i + " not laid out");
        return open(p, i);
    }

    function test_jira_required_fields_and_server_options() {
        const workflow = createTemporaryQmlObject('import TodoCpp; JiraTransitionDialog {}', host);
        verify(workflow !== null);
        compare(workflow.sending, false);
        const dialog = createTemporaryQmlObject('import TodoCpp; TicketDialog {}', host);
        verify(dialog !== null);
        compare(dialog.ready, false);
        const fields = createTemporaryQmlObject('import TodoCpp; TrackerFormFields {}', host);
        verify(fields !== null);
        fields.fields = [{key:"tier", kind:"choice", required:true, label:"Tier", options:[{id:"12",label:"High"}]},
                         {key:"due", kind:"date", required:true, label:"Due", options:[]}];
        compare(fields.complete, false);
        fields.values = {tier:"wrong",due:"2026-09-10"};
        compare(fields.complete, false);
        fields.values = {tier:"12",due:"2026-09-10"};
        compare(fields.complete, true);
        verify(fields.summary().includes("High"));
        fields.values = {tier:"12", due:"2026-02-29"};
        compare(fields.complete, false);
        fields.fields = [{key:"when", kind:"datetime", required:true, label:"When", options:[]},
                         {key:"people", kind:"users", required:true, label:"People", options:[]}];
        fields.values = {when:"2026-09-11T09:00", people:"a,b"};
        compare(fields.complete, false);
        fields.values = {when:"2026-09-11T09:00+03:00", people:"a,b"};
        compare(fields.complete, true);
        fields.names = {".a":"Alice", ".b":"Bob"};
        verify(fields.summary().includes("Alice (a), Bob (b)"));
        fields.values = {when:"2026-09-11T09:00+03:00", people:"a,a"};
        compare(fields.complete, false);
        fields.address = "different";
        verify(!fields.summary().includes("Alice"));
        const worklog = createTemporaryQmlObject('import TodoCpp; WorklogDialog {}', host);
        verify(worklog !== null);
        compare(worklog.canSend, false);
        compare(worklog.duration(3661), "01:01:01");
    }

    function test_file_filter_and_character_offsets_keep_the_target() {
        const files = [{path:"a/lib.js"},{path:"src/Retry.cpp",oldPath:"src/Old.cpp"},{path:"tests/retry_spec.cpp"}];
        compare(Diff.matchingFiles(files, "Retry"), [1,2]);
        compare(Diff.matchingFiles(files, "Old.cpp"), [1]);
        compare(Diff.matchingFiles(files, "tests\\ retry"), [2]);
        compare(Diff.matchingFiles(files, "missing"), []);
        const lines = ReviewIndex.parse("@@ -12,2 +12,2 @@\r\n   before 🚀\r\n- fail();\r\n+ retry();\r\n");
        const doc = lines;
        compare(doc.code, "@@ -12,2 +12,2 @@\n  before 🚀\n fail();\n retry();\n");
        compare(doc.added, 1);
        compare(doc.removed, 1);
        compare(doc.lineAt(doc.code.indexOf("retry")), 3);
        compare(doc.lineAt(doc.code.length), 4);
        for (let i=0; i<doc.length; ++i) compare(doc.lineAt(doc.offset(i)), i);
    }

    function test_review_keeps_the_active_diff_and_bounds_cached_contexts() {
        const dialog = createTemporaryQmlObject("import TodoCpp; ReviewDialog {}", host);
        dialog.version = { files:Array.from({length: 40}, (_, i) => ({
            path: "src/file" + i + ".cpp", patch: "@@ -1 +1 @@\n-old\n+new" + i
        })) };
        dialog.fileIndex = 0;
        const active = dialog.fileRows(0);
        for (let i = 1; i < dialog.files.length; ++i) dialog.fileRows(i);
        compare(dialog.parsedFiles.size, dialog.fileCacheLimit);
        verify(dialog.fileRows(0) === active);
        verify(!dialog.parsedFiles.has(1));
        compare(dialog.fileRows(1).row(2).text, "+new1");
        dialog.version = { files:[] };
        compare(dialog.parsedFiles.size, 0);
        dialog.version = { files:[{path:"src/replaced.cpp", patch:"@@ -1 +1 @@\n-old\n+replacement"}] };
        compare(dialog.fileRows(0).row(2).text, "+replacement");
    }

    function test_file_tree_keeps_server_indices_and_unambiguous_thread_targets() {
        const files = [{path:"src/lib/a.cpp"}, {path:"tests/retry.cpp"},
                       {path:"src/lib/b.cpp",oldPath:"src/legacy.cpp"}, {path:"README.md"}];
        const folded = new Set(["src/lib"]);
        const tree = Diff.fileTree(files, "", folded);
        compare(tree.order, [0,1,3]);
        compare(tree.all, [0,2,1,3]);
        verify(tree.hidden.has(0));
        compare(tree.headings.get(0), "src/lib");
        const search = Diff.fileTree(files, "legacy", folded);
        compare(search.order, [2]);
        verify(search.searching && !search.hidden.size && folded.has("src/lib"));
        compare(files.map(f => f.path), ["src/lib/a.cpp","tests/retry.cpp","src/lib/b.cpp","README.md"]);

        const notes = [{id:"before", side:"LEFT", path:"src/legacy.cpp", line:8, diffHead:"h1"},
                       {id:"after", side:"RIGHT", path:"src/lib/b.cpp", line:6, diffHead:"h1"},
                       {id:"stale", side:"RIGHT", path:"src/lib/b.cpp", line:5, diffHead:"h0"},
                       {id:"old", side:"RIGHT", path:"src/lib/a.cpp", line:3, outdated:true},
                       {id:"general", line:0}];
        const current = Diff.discussionsInFiles(notes, "gitlab", "h1", false, files);
        compare(current.size, 1);
        compare(current.get(2).map(t => t.id), ["after", "before"]);
        compare(Diff.discussionsInFiles(notes, "gitlab", "h1", true, files).size, 0);
        const duplicate = files.concat([{path:"src/lib/b.cpp",oldPath:"src/legacy.cpp"}]);
        compare(Diff.discussionsInFiles(notes, "gitlab", "h1", false, duplicate).size, 0);
    }

    Component {
        id: patchSurface
        ReviewPatch {
            width: parent ? parent.width : 440
            height: 312
            path: "src/Retry.cpp"
            loading: false
            failed: false
            canComment: true
            showPath: true
            busy: false
            anchorRow: -1
            selection: ({})
            property string choice: ""
            onComment: row => choice = row.side + "/" + (row.startLine ? row.startLine + "-" : "") + row.line
            onRead: thread => choice = thread.id
            lines: ReviewIndex.parse("@@ -20,2 +20,3 @@\n-original();\n+prepare();\n+retry();\n done();")
            comments: ({"3":[{id:"thread-12"}]})
        }
    }

    function test_more_files_preserve_page_addresses_and_refuse_changed_revisions() {
        const first = {head:"h", base:"b", start:"s", target:"main", page:1,
                       files:[{path:"a"}], next:true};
        const second = {head:"h", base:"b", start:"s", target:"main", page:2,
                        files:[{path:"b"}], next:true};
        const last = Object.assign({}, second, {page:3, files:[], next:false});
        const combined = Diff.extendPage(first, second);
        compare(combined.files.map(f => f.path), ["a","b"]);
        compare(combined.files.map(f => f.page), [1,2]);
        compare(combined.through, 2);
        compare(combined.page, 1);
        compare(combined.next, true);
        compare(Diff.extendPage(second, first), combined);
        compare(Diff.extendPage(combined, last).files, combined.files);
        compare(Diff.extendPage(combined, last).next, false);
        compare(Diff.extendPage(first, last), null);
        for (const key of ["head","base","start","target"]) {
            const changed = Object.assign({}, second);
            changed[key] = "new";
            compare(Diff.extendPage(first, changed), null);
        }
        compare(Diff.extendPage(first, Object.assign({}, second, {files:first.files})), null);
        compare(first.files[0].page, undefined);
        compare(first.next, true);
    }

    function test_complete_diff_clears_only_the_pagination_warning() {
        const first = {head:"h", page:1, next:true, readOnly:true, partial:true, files:[{path:"a"}]};
        const last = {head:"h", page:2, next:false, readOnly:true, partial:true, files:[{path:"b"}]};
        compare(Diff.extendPage(first, last).partial, false);
        compare(Diff.extendPage(last, first).partial, false);
        compare(Diff.extendPage(first, Object.assign({}, last, {files:[]})).partial, false);
        compare(Diff.extendPage(first, Object.assign({}, last, {next:true})).partial, true);
        // A server-side limit can exclude entire files without flagging any returned patch.
        for (const limit of [{limited:true}, {timeout:true}, {totalFiles:3}]) {
            const end = Object.assign({}, last, limit);
            compare(Diff.extendPage(first, end).partial, true);
            compare(Diff.extendPage(end, first).partial, true);
            compare(Diff.extendPage(first, Object.assign({}, end, {files:[]})).partial, true);
            compare(Diff.extendPage(Object.assign({}, first, limit), last).partial, true);
        }
        const folded = Object.assign({}, first, {files:[{path:"a", partial:true}]});
        const combined = Diff.extendPage(folded, last);
        compare(combined.partial, true);
        compare(Diff.isPartial(combined, [{path:"a", patch:"+all"}, last.files[0]]), false);
        const large = Object.assign({}, first, {limited:true,
                                              files:Array.from({length:500}, (_, i) => ({path:"f"+i}))});
        const window = Diff.extendPage(large, last);
        compare(window.files, last.files);
        compare(window.limited, true);
        compare(window.page, 2);
        compare(window.partial, true);
        compare(first.partial, true);
        compare(last.limited, undefined);
    }

    function test_multiple_discussions_on_a_line_have_individual_targets() {
        const patch = createTemporaryObject(patchSurface, host);
        verify(!!patch);
        patch.comments = ({"3":[{id:"one", notes:[{author:"first",body:"Response?"}]},
                                 {id:"two", notes:[{author:"second",displayName:"Ana May",body:"Which timeout?"}]}]});
        waitForRendering(patch);
        const first = findChild(patch, "review-line-thread-3");
        verify(first && first.visible);
        mouseClick(first);
        const menu = findChild(patch, "review-line-threads");
        tryCompare(menu, "visible", true);
        compare(menu.count, 2);
        compare(menu.itemAt(1).text, "Ana May");
        compare(menu.itemAt(1).note, "Which timeout?");
        compare(patch.choice, "");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        compare(patch.choice, "");
        mouseClick(first);
        tryCompare(menu, "visible", true);
        tryCompare(menu, "opened", true);
        waitForRendering(menu.contentItem);
        mouseClick(menu.itemAt(1));
        tryCompare(patch, "choice", "two");
        tryCompare(menu, "visible", false);
    }

    function test_select_multiple_lines_and_shift_click_use_one_exact_range() {
        const patch = createTemporaryObject(patchSurface, host);
        waitForRendering(patch);
        const code = findChild(patch, "review-code");
        patch.focusCode();
        const first = code.text.indexOf("prepare");
        const end = code.text.indexOf("done();");
        code.select(first, end);
        keyClick(Qt.Key_Return); // existing thread at the end must not steal it
        compare(patch.choice, "RIGHT/20-21");
        patch.choice = "";
        code.select(end, first);
        mouseClick(findChild(patch, "review-add-comment-2"));
        compare(patch.choice, "RIGHT/20-21");
        code.deselect();
        patch.choice = "";
        patch.selection = {side:"RIGHT", line:20};
        mouseClick(findChild(patch, "review-add-comment-3"), 4, 4, Qt.LeftButton, Qt.ShiftModifier);
        compare(patch.choice, "RIGHT/20-21");
        patch.choice = "";
        mouseClick(findChild(patch, "review-add-comment-3"));
        compare(patch.choice, "RIGHT/21", "Shift from the previous click did not leak");
        patch.choice = "";
        code.select(code.text.indexOf("original"), code.text.indexOf("retry") + 2);
        keyClick(Qt.Key_Return);
        compare(patch.choice, "", "a replacement is not silently shortened to one side");
        patch.selection = {};
        patch.lines = ReviewIndex.parse("@@ -20,1 +20,1 @@\n-removed\n+added\n@@ -50,1 +50,1 @@\n-old\n+new");
        tryVerify(() => patch.ready && code.text.includes("new"));
        code.select(code.text.indexOf("added"), code.text.indexOf("new")+1);
        compare(patch.selectedRange(5, false, true), null, "never span hidden code between hunks");
    }

    function test_multi_line_draft_has_its_own_address_and_validates_both_endpoints() {
        const dialog = createTemporaryQmlObject('import TodoCpp; ReviewDialog {}', host);
        const file = {path:"src/Retry.cpp", oldPath:"src/Retry.cpp",
            patch:"@@ -20,2 +20,3 @@\n-original();\n+prepare();\n+retry();\n done();"};
        dialog.version = {head:"h1", page:1, files:[file]};
        dialog.targetKey = "test";
        dialog.fileIndex = 0;
        dialog.chooseLine({side:"RIGHT", line:21, startLine:20});
        compare(dialog.threadId, 'line:["src/Retry.cpp","RIGHT",21,20]');
        compare(dialog.place, "src/Retry.cpp:20–21");
        const item = Object.assign({thread:dialog.threadId, body:"check", head:"h1"}, dialog.selection);
        compare(dialog.lineInFiles(item).row.startLine, 20);
        compare(dialog.lineInFiles(Object.assign({}, item, {startLine:18})), null);
        compare(dialog.lineInFiles(Object.assign({}, item, {startLine:21})), null);
        dialog.chooseLine({side:"RIGHT", line:21});
        compare(dialog.threadId, 'line:["src/Retry.cpp","RIGHT",21]');
    }

    function test_selectable_diff_and_gutter_are_independent() {
        const patch = createTemporaryObject(patchSurface, host);
        verify(!!patch);
        waitForRendering(patch);
        const code = findChild(patch, "review-code");
        verify(!!code && code.readOnly && code.selectByMouse);
        const offset = code.text.indexOf("prepare");
        verify(offset > 0);
        const end = code.text.indexOf("done();");
        verify(end > offset);
        code.select(offset, end);
        compare(code.selectedText.replace(/\u2029/g, "\n"), "prepare();\nretry();\n");
        compare(patch.choice, "");
        const number = findChild(patch, "review-add-comment-1");
        verify(number && number.visible && number.enabled);
        mouseClick(number);
        compare(patch.choice, "LEFT/20");
        const thread = findChild(patch, "review-line-thread-3");
        verify(thread && thread.visible);
        mouseClick(thread);
        compare(patch.choice, "thread-12");
        code.cursorPosition = offset;
        patch.focusCode();
        keyClick(Qt.Key_Return);
        compare(patch.choice, "RIGHT/20");
        patch.busy = true;
        keyClick(Qt.Key_Return);
        verify(!number.enabled);
        patch.busy = false;
        const search = findChild(patch, "review-find-code");
        const point = search.mapToItem(patch, search.width / 2, search.height / 2);
        verify(point.x > patch.width - search.width, "the search target is on the outside edge from the first frame");
        mouseClick(search);
        tryVerify(() => patch.finding);
        keyClick(Qt.Key_Escape);
        tryVerify(() => code.activeFocus && !patch.finding);
    }

    function test_in_code_discussion_preserves_offsets_selection_and_last_line() {
        const patch = createTemporaryObject(patchSurface, host);
        waitForRendering(patch);
        const code = findChild(patch, "review-code");
        const dock = findChild(patch, "review-inlay");
        tryVerify(() => patch.ready && !!code && !!dock);
        const source = code.text;
        const begin = source.indexOf("prepare");
        const end = source.indexOf("done");
        code.select(begin, end);
        const selection = code.selectedText;
        const originalY = code.positionToRectangle(end).y;
        const canUndo = code.canUndo;
        patch.discussionHeight = 82;
        patch.discussionRow = 2;
        tryVerify(() => dock.visible && dock.height === 82 && code.positionToRectangle(end).y >= originalY + 82);
        compare(code.text, source);
        compare(code.selectedText, selection);
        compare(code.selectionStart, begin);
        compare(code.selectionEnd, end);
        compare(code.canUndo, canUndo);
        verify(dock.y + dock.height <= code.y + code.positionToRectangle(source.indexOf("retry")).y);
        patch.discussionRow = 4;
        tryVerify(() => dock.visible && code.positionToRectangle(end).y === originalY);
        verify(dock.y > code.y + originalY);
        compare(code.selectedText, selection);
        patch.discussionRow = -1;
        tryVerify(() => !dock.visible && patch.spacedAt === -1);
        compare(code.text, source);
        compare(code.canUndo, canUndo);
        compare(code.selectedText, selection);
    }

    function test_switch_file_and_language_without_showing_an_old_diff() {
        const patch = createTemporaryObject(patchSurface, host);
        const code = findChild(patch, "review-code");
        tryVerify(() => patch.ready && code.text.includes("prepare();"));
        patch.loading = true;
        patch.lines = ReviewIndex.parse("@@ -1 +1 @@\n-void obsolete();\n+def request():");
        patch.path = "src/retry.py";
        patch.loading = false;
        patch.visible = false;
        wait(30);
        verify(!patch.ready);
        patch.visible = true;
        tryVerify(() => patch.ready && code.text.includes("def request():"));
        verify(!code.text.includes("prepare();"));
        patch.lines = ReviewIndex.parse("@@ -1 +1 @@\n-a\n+fn ready() {}");
        patch.path = "src/lib.rs";
        patch.search();
        tryVerify(() => patch.finding);
        const bar = findChild(patch, "review-code-find");
        findChild(bar, "note-find-field").text = "ready";
        tryCompare(bar, "totalMatches", 1);
        compare(code.getText(bar.matches[bar.current], bar.matches[bar.current] + 5), "ready");
        patch.lines = ReviewIndex.parse("");
        tryCompare(code, "length", 0);
    }

    function test_deep_diff_scroll_and_wrap_keep_the_line_address() {
        const patch = createTemporaryObject(patchSurface, host);
        verify(!!patch);
        patch.width = 352;
        patch.height = 263;
        const code = findChild(patch, "review-code");
        const text = "@@ -16 +29,501 @@\n-original\n" + Array.from({length:501},
            (_, i) => "+line_" + i + "(" + (i % 25 === 0 ? "payload".repeat(12) : "n") + ");").join("\n");
        patch.lines = ReviewIndex.parse(text);
        waitForRendering(patch);
        patch.focusCode();
        patch.center(502);
        tryVerify(() => patch.firstRow > 440);
        const last = findChild(patch, "review-add-comment-502");
        verify(!!last && last.visible && last.enabled);
        compare(patch.cursorRow, 502);
        mouseClick(last);
        compare(patch.choice, "RIGHT/529");
    }

    function test_dragging_a_big_diff_keeps_the_last_gutter_actions_on_their_lines() {
        const pane = createTemporaryObject(patchSurface, host);
        const scroll = findChild(pane, "review-diff");
        const input = "@@ -11 +1,100000 @@\n-void obsolete();\n" +
            Array.from({length:100000}, (_, i) => "+void run_" + i + "() {}").join("\n");
        pane.lines = ReviewIndex.parse(input);
        pane.comments = ({"100001":[{id:"tail"}]});
        waitForRendering(pane);
        tryVerify(() => pane.ready);
        compare(pane.doc.length, 100002);
        // Same number of visible lines, very different offsets per row.
        // Jump directly, without a second scroll event to refresh the gutter.
        scroll.contentY = scroll.contentHeight - scroll.height;
        tryCompare(pane, "end", pane.doc.length);
        compare(pane.firstRow, pane.rowAt(scroll.contentY) - 1);
        const last = findChild(pane, "review-add-comment-100001");
        verify(last && last.visible && last.enabled);
        const center = last.mapToItem(scroll, last.width / 2, last.height / 2);
        verify(center.y > 0 && center.y < scroll.height);
        mouseClick(last);
        compare(pane.choice, "RIGHT/100000");
        const thread = findChild(pane, "review-line-thread-100001");
        verify(thread && thread.visible && thread.enabled);
        mouseClick(thread);
        compare(pane.choice, "tail");
        scroll.contentY = 0;
        tryCompare(pane, "firstRow", 0);
        const first = findChild(pane, "review-add-comment-2");
        verify(first && first.visible && first.enabled);
        mouseClick(first);
        compare(pane.choice, "RIGHT/1");
    }

    function test_large_patch_virtual_inlay_migrates_with_the_native_text_window() {
        const pane = createTemporaryObject(patchSurface, host);
        const code = findChild(pane, "review-code");
        const scroll = findChild(pane, "review-diff");
        pane.lines = ReviewIndex.parse("@@ -1 +1,6000 @@\n-void obsolete();\n" +
            Array.from({length:6000}, (_, i) => "+void run_" + i + "() {}").join("\n"));
        waitForRendering(pane);
        tryVerify(() => pane.ready && pane.windowed);
        const cleanHeight = scroll.contentHeight;
        const before = code.positionToRectangle(pane.doc.offset(6)).y;
        pane.discussionRow = 5;
        pane.discussionHeight = 104;
        tryVerify(() => pane.inlay && pane.discussionDock.visible && code.positionToRectangle(pane.doc.offset(6)).y >= before + 104);
        compare(scroll.contentHeight, cleanHeight + pane.roomHeight);
        pane.selectDocument();
        scroll.contentY = scroll.contentHeight - scroll.height;
        tryVerify(() => pane.firstRow > 5900 && !pane.discussionDock.visible);
        compare(pane.farAnchor, 0);
        compare(pane.farCursor, pane.doc.chars);
        verify(code.length < pane.doc.chars / 3);
        compare(pane.virtualRow(pane.virtualY(5900) + Theme.spSm), 5900);
        scroll.contentY = 0;
        tryVerify(() => pane.discussionDock.visible && code.positionToRectangle(pane.doc.offset(6)).y >= before + 104);
        compare(pane.farCursor, pane.doc.chars);
        pane.discussionRow = 5835;
        pane.revealDiscussion();
        tryVerify(() => pane.discussionDock.visible && pane.begin > 5300);
        compare(pane.spacedAt, pane.doc.offset(5835) - pane.firstOffset);
        verify(pane.discussionDock.y + pane.discussionDock.height <= scroll.contentY + scroll.height + 1);
        pane.discussionRow = -1;
        tryVerify(() => !pane.discussionDock.visible && pane.spacedAt === -1);
        compare(scroll.contentHeight, cleanHeight);
    }

    function test_large_patch_scroll_find_and_selection_keep_absolute_addresses() {
        const pane = createTemporaryObject(patchSurface, host);
        const code = findChild(pane, "review-code");
        const scroll = findChild(pane, "review-diff");
        const bar = findChild(pane, "review-code-find");
        const input = "@@ -11 +1,6000 @@\n-void obsolete();\n" +
            Array.from({length:6000}, (_, i) => "+void run_" + i + "() {}").join("\n");
        pane.lines = ReviewIndex.parse(input);
        pane.comments = ({});
        waitForRendering(pane);
        tryVerify(() => pane.ready);
        verify(pane.windowed);
        verify(code.length < pane.doc.chars / 3);
        compare(pane.doc.length, 6002);
        compare(pane.doc.anchor("LEFT", 11), 1);
        compare(pane.doc.anchor("RIGHT", 11), 12);
        compare(pane.doc.added, 6000);
        compare(pane.doc.removed, 1);
        compare(pane.doc.changeCount, 1);
        scroll.contentY = scroll.contentHeight - scroll.height;
        tryVerify(() => pane.firstRow > 5900);
        const end = findChild(pane, "review-add-comment-6001");
        verify(end && end.visible && end.enabled);
        mouseClick(end);
        compare(pane.choice, "RIGHT/6000");
        pane.focusCode();
        keyClick(Qt.Key_Home, Qt.ControlModifier);
        tryCompare(pane, "cursorRow", 0);
        compare(pane.firstRow, 0);
        keyClick(Qt.Key_End, Qt.ControlModifier);
        tryCompare(pane, "cursorRow", 6001);
        verify(pane.firstRow > 5900);
        pane.search();
        const field = findChild(bar, "note-find-field");
        field.text = "run_3400()";
        tryCompare(bar, "totalMatches", 1);
        tryVerify(() => pane.firstRow > 3350 && pane.firstRow < 3402);
        tryVerify(() => {
            const hit = findChild(pane, "note-find-current");
            if (!hit || !hit.visible || hit.width < 5) return false;
            const y = hit.mapToItem(scroll, 0, 0).y;
            return y >= -1 && y + hit.height <= scroll.height + 1;
        });
        keyClick(Qt.Key_Escape);
        tryCompare(code, "selectedText", "run_3400()");
        compare(pane.cursorRow, 3402);
        const place = pane.place();
        pane.center(5001);
        pane.restorePlace(place);
        compare(pane.place().row, place.row);
        compare(pane.place().cursor, place.cursor);
        keyClick(Qt.Key_A, Qt.ControlModifier);
        compare(pane.farAnchor, 0);
        compare(pane.farCursor, pane.doc.chars);
        scroll.contentY = 0;
        tryCompare(pane, "begin", 0);
        compare(pane.farCursor, pane.doc.chars);
        compare(code.selectionStart, 0);
        compare(code.selectionEnd, code.length);
        verify(pane.doc.code.endsWith("void run_5999() {}"));
        pane.path = "src/other.cpp";
        pane.lines = ReviewIndex.parse("@@ -12 +18 @@\n-old\n+new");
        tryVerify(() => pane.ready && code.text.endsWith("new"));
        compare(pane.farAnchor, -1);
        compare(pane.firstRow, 0);
        compare(code.selectionStart, code.selectionEnd);
    }

    function test_review_progress_scoped_to_account_comparison_and_exact_path() {
        const state = createTemporaryQmlObject('import TodoCpp; ReviewReading {}', host);
        const paths = ["left/config.yml", "right/config.yml"];
        state.openRevision("account-A/mr1/old/new", true);
        verify(!state.viewed(paths[0]));
        state.toggle(paths[0]);
        verify(state.viewed(paths[0]));
        verify(!state.viewed(paths[1]));
        state.remember(paths[1], 3, {row:42, delta:4, x:6, cursor:555, body:"must not be retained"});
        state.leave();
        for (const id of ["account-B/mr1/old/new", "account-A/mr1/other/new", "account-A/mr1/old/updated"]) {
            state.openRevision(id, true);
            compare(state.page, 1);
            compare(state.lastFile(paths), -1);
            verify(!state.viewed(paths[0]));
            compare(state.place(paths[1]).row, undefined);
        }
        state.openRevision("account-A/mr1/old/new", true);
        compare(state.page, 3);
        compare(state.lastFile(paths), 1);
        compare(state.lastFile([paths[1], paths[0]]), 0);
        compare(state.place(paths[1]).row, 42);
        compare(state.place(paths[1]).body, undefined);
        verify(state.viewed(paths[0]));
        state.toggle(paths[0]);
        verify(!state.viewed(paths[0]));
    }

    function test_next_change_and_expanded_context_respect_the_hunk() {
        const pane = createTemporaryObject(patchSurface, host);
        pane.lines = ReviewIndex.parse("@@ -10,4 +10,5 @@\n same\n-first\n+new\n+extra\n same\n-then\n+now\n@@ -200 +201 @@\n-old\n+last");
        waitForRendering(pane);
        tryVerify(() => pane.ready);
        compare(pane.doc.changeCount, 3);
        const next = findChild(pane, "review-next-change");
        const prev = findChild(pane, "review-previous-change");
        verify(next.visible && prev.visible);
        mouseClick(next);
        compare(pane.cursorRow, 6);
        mouseClick(next);
        compare(pane.cursorRow, 9);
        mouseClick(prev);
        compare(pane.cursorRow, 6);
        const context = Diff.excerpt(pane.doc, 4, true);
        verify(context.expandable);
        compare(context.lines.length, 7);
        compare(context.lines.filter(r => r.marked).length, 1);
        compare(context.lines.filter(r => r.marked)[0].text, "+extra");
        verify(context.lines.every(r => r.number < 200));
    }

    function test_diff_targets_use_correct_side_and_independent_line_numbers() {
        const dialog = createTemporaryQmlObject('import TodoCpp; ReviewDialog {}', host);
        verify(dialog !== null);
        const rows = ReviewIndex.parse("--- src/a\n+++ src/b\n@@ -21,2 +23,3 @@\n same\n-old\n+new\n+extra\n@@ -70,0 +85 @@\n+last");
        compare(rows.row(0).side, "");
        compare(rows.row(3).side, "");
        compare(rows.row(4).side, "LEFT");
        compare(rows.row(4).line, 22);
        compare(rows.row(5).side, "RIGHT");
        compare(rows.row(5).line, 24);
        compare(rows.row(8).line, 85);
    }

    Component {
        id: discussion
        ReviewFeed {
            width: parent ? parent.width : 460
            height: 565
            waits: [{id:"a",wait:"me"}]
            target: ({provider:"gitlab",canReview:false,threadsEnabled:true})
            history: ({})
            selected: ""
            fetching: false
            locked: false
            contextFor: thread => ({file:0, at:2, previous:false, lines:[
                {number:21,text:"-old",side:"LEFT",marked:false},
                {number:21,text:"+new",side:"RIGHT",marked:true}]})
            discussions: [
                {id:"b",notes:[{id:"b1",author:"bot",body:"Build complete"}]},
                {id:"a",reply:true,path:"a.cpp",place:"a.cpp:21",line:21,
                 notes:[{id:"a1",author:"ir",displayName:"Ira Green",email:"ir@example.invalid",
                         at:"2026-10-24T18:11:00Z",body:"Can we retry?"},
                        {id:"a2",author:"dev",displayName:"Alex Knox",body:"Yes"}]}]
        }
    }

    function test_people_and_code_have_real_space_in_the_discussion_feed() {
        const feed = createTemporaryObject(discussion, host);
        tryVerify(() => feed.count === 2 && !!feed.itemAtIndex(0));
        const first = feed.itemAtIndex(0);
        const name = findChild(first, "review-name-a1");
        const avatar = findChild(first, "review-avatar-a1");
        const snippet = findChild(first, "review-snippet-a-1");
        const person = findChild(first, "review-person-a1");
        const menu = findChild(feed, "review-person-menu");
        verify(!!name && !!person && !!avatar && !!snippet && !!menu);
        for (const w of [480, 340, 620]) {
            feed.width = w;
            tryVerify(() => name.visible && name.width > 40 && name.height > 10);
            compare(name.text, "Ira Green");
            verify(avatar.visible && avatar.width > 20);
            compare(avatar.initials, "IG");
            // The header can still have a valid width from the previous
            // layout pass while the snippet is waiting for its new width.
            tryVerify(() => snippet.visible && snippet.width > w * .6 && snippet.width <= w
                            && snippet.modelData.marked && name.mapToItem(first, name.width, 0).x <= first.width,
                      1000, "Diff and author after resize to " + w);
            const sent = findChild(first, "review-name-a2");
            tryVerify(() => sent.visible && sent.width > 40, 1000, "Reply name at " + w);
            compare(sent.text, "Alex Knox");
        }
        const contact = findChild(first, "review-contact-a1");
        tryVerify(() => contact.visible && contact.text === "ir@example.invalid");
        const reply = findChild(first, "review-compose-a");
        const last = findChild(first, "review-message-a2");
        tryVerify(() => reply.visible && reply.mapToItem(first, 0, 0).y >= last.mapToItem(first, 0, last.height).y);
        mouseClick(person, 14, person.height / 2);
        tryCompare(menu, "opened", true);
        compare(menu.email, "ir@example.invalid");
        compare(menu.handle, "@ir");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        verify(feed.visible && name.visible);
        feed.onlyMine = true;
        tryCompare(feed, "count", 1);
        feed.onlyMine = false;
        tryCompare(feed, "count", 2);
    }

    function test_context_keeps_the_original_side_revision_and_path() {
        const file = {path:"api/new.cpp", oldPath:"api/old.cpp"};
        const rows = ReviewIndex.parse("@@ -20,3 +20,3 @@\n before\n-beforeCall()\n+afterCall()\n next\n@@ -78 +78 @@\n-t\n+z");
        const read = index => { compare(index, 0); return rows; };
        const left = {path:file.oldPath, side:"LEFT", line:21, diffHead:"h1"};
        const right = {path:file.path, side:"RIGHT", line:21, diffHead:"h1"};
        const context = (t, version) => Diff.context(t, "gitlab", version, false, [file], read, hunk => ReviewIndex.parse(hunk));
        compare(context(left, "h1").at, 2);
        compare(context(right, "h1").at, 3);
        compare(context(left, "h1").lines.filter(x => x.marked)[0].text, "-beforeCall()");
        compare(context(right, "h1").lines.filter(x => x.marked)[0].text, "+afterCall()");
        compare(context(right, "h1").lines.some(x => x.number === 78), false);
        compare(context(right, "h2").previous, true);
        compare(context(right, "h2").file, -1);
        compare(context(Object.assign({}, right, {diffHead:""}), "h1").file, -1);
        compare(context(Object.assign({}, right, {path:file.oldPath}), "h1").file, -1);
        const old = Diff.context(Object.assign({}, left, {outdated:true, originalLine:7,
                          hunk:"@@ -7 +7 @@\n-first\n+second"}), "github", "h2", false, [file], read, hunk => ReviewIndex.parse(hunk));
        compare(old.file, -1);
        compare(old.previous, true);
        compare(old.lines[0].text, "-first");
        compare(old.lines[0].marked, true);
    }

    function test_ranges_match_only_their_side_and_cannot_jump_between_revisions_or_renames() {
        const file = {path:"api/new.cpp",oldPath:"api/old.cpp"};
        const raw = "@@ -18,5 +30,5 @@\n before\n-a\n+b\n-c\n+d\n-e\n+f\n last";
        const rows = ReviewIndex.parse(raw);
        const read = index => { compare(index,0); return rows; };
        const left = {path:file.path, side:"LEFT", line:21, startLine:19, reviewHead:"h1"};
        const right = {path:file.path, side:"RIGHT", line:33, startLine:31, diffHead:"h1"};
        const context = (t, provider, files) => Diff.context(t, provider, "h1", false, files || [file],
            read, hunk => ReviewIndex.parse(hunk), true);
        const marks = c => c.lines.filter(r => r.marked).map(r => r.text).join(",");
        compare(marks(context(left,"github")), "-a,-c,-e");
        compare(marks(context(right,"gitlab")), "+b,+d,+f");
        compare(context(left,"gitlab").file,-1);
        const renamed = Object.assign({},left,{path:file.oldPath,diffHead:"h1"});
        compare(marks(context(renamed,"gitlab")), "-a,-c,-e");
        compare(marks(context(renamed,"github")), "-a,-c,-e");
        const ambiguous = context(left,"github",[file,{path:"api/other.cpp",oldPath:file.path}]);
        compare(ambiguous.file,-1);
        verify(!ambiguous.absent);
        const old = context(Object.assign({},left,{reviewHead:"h0",originalLine:20,originalStartLine:19,hunk:raw}),"github");
        verify(old.previous);
        compare(old.file,-1);
        compare(marks(old),"-a,-c");
        const missing = context(Object.assign({},left,{line:0,originalLine:21,hunk:raw}),"github");
        verify(missing.previous);
        compare(missing.file,-1);
        compare(marks(missing),"-e");
        const clipped = context(Object.assign({},right,{startLine:12}),"gitlab");
        compare(marks(clipped),"+f");
    }

    function test_long_discussion_has_an_earlier_page_only_when_its_source_is_available() {
        const messages = (from,n) => Array.from({length:n}, (_,i) => ({
            id:String(i+from), author:"dev", body:"Comment " + (i+from)}));
        const feed = createTemporaryObject(discussion,host);
        const target = {provider:"github", connected:true, head:"h1"};
        feed.target = target;
        const topic = {id:"conversation",last:"70",before:"a",count:70,notes:messages(51,20),reviewHead:"h1"};
        feed.discussions = [topic];
        tryVerify(() => feed.count === 1 && !!feed.itemAtIndex(0));
        const card = feed.itemAtIndex(0);
        const earlier = findChild(card,"review-history-conversation");
        verify(earlier && !earlier.visible);
        compare(card.hiddenCount,17);
        const more = findChild(card,"review-more-notes-conversation");
        verify(more && more.visible);
        mouseClick(more);
        tryCompare(card,"hiddenCount",0);
        feed.positionViewAtBeginning();
        waitForRendering(feed);
        tryCompare(earlier,"visible",true);
        feed.target = Object.assign({}, target, {connected:false});
        tryCompare(earlier,"visible",false);
        feed.target = Object.assign({}, target, {head:"h2"});
        compare(earlier.visible,false);
        feed.target = target;
        tryCompare(earlier,"visible",true);
        let requested = "";
        feed.earlier.connect((thread,last,before) => { requested = thread + "/" + last + "/" + before; });
        mouseClick(earlier);
        compare(requested,"conversation/70/a");
        const buttonY = earlier.mapToItem(feed,0,0).y;
        feed.history = ({conversation:{cursor:"a",last:"70",before:"",notes:messages(1,51)}});
        feed.historyArrived(topic);
        tryCompare(earlier,"visible",false);
        compare(card.notes.length,70);
        compare(card.notes[0].id,"1");
        compare(card.notes[69].id,"70");
        compare(card.begin,0);
        compare(card.end,50);
        const newer = findChild(card,"review-newer-conversation");
        verify(newer && newer.visible);
        waitForRendering(feed);
        tryVerify(() => Math.abs(newer.mapToItem(feed,0,0).y - buttonY) < 3);
        mouseClick(newer);
        tryCompare(card,"begin",50);
        compare(card.end,70);
        verify(findChild(card,"review-message-70").visible);
        waitForRendering(feed);
        mouseClick(earlier);
        tryCompare(card,"begin",0);
        compare(requested,"conversation/70/a");
    }

    function test_one_long_conversation_pages_locally_without_hiding_other_threads_or_jumping() {
        const feed = createTemporaryObject(discussion,host);
        const messages = Array.from({length:300}, (_,i) => ({
            id:String(i+1), author:"dev", body:"Comment " + (i+1)}));
        feed.discussions = [{id:"long",last:"300",count:300,notes:messages},feed.discussions[0]];
        let requests = 0;
        feed.earlier.connect(() => requests++);
        tryVerify(() => feed.count === 2 && !!feed.itemAtIndex(0));
        const card = feed.itemAtIndex(0);
        compare(card.hiddenCount,297);
        const more = findChild(card,"review-more-notes-long");
        verify(more && more.visible);
        mouseClick(more);
        tryCompare(card,"hiddenCount",0);
        waitForRendering(feed);
        const older = findChild(card,"review-history-long");
        const range = findChild(card,"review-message-range-long");
        verify(older && older.visible && range.visible);
        compare(range.text,"251–300 / 300");
        const y = older.mapToItem(feed,0,0).y;
        verify(y >= 0 && y < feed.height);
        for (let i=1;i<=5;++i) {
            mouseClick(older);
            tryCompare(card,"page",i);
            compare(card.begin,250-50*i);
            compare(card.end,300-50*i);
            compare(feed.count,2);
            compare(requests,0);
            waitForRendering(feed);
            verify(Math.abs(range.mapToItem(feed,0,0).y-y)<3);
        }
        compare(range.text,"1–50 / 300");
        verify(!older.visible);
        const latest = findChild(card,"review-latest-long");
        verify(latest.visible);
        mouseClick(latest);
        tryCompare(card,"page",0);
        compare(range.text,"251–300 / 300");
        verify(findChild(card,"review-message-300").visible);
    }

    function test_unlinked_reply_has_its_own_address_and_no_destination_on_the_current_review() {
        const dialog = createTemporaryQmlObject('import TodoCpp; ReviewDialog {}', host);
        const row = {localKey: "local:old", thread: "d1", head: "abc", body: "A only", url: tc.url, account: "Work"};
        dialog.draftRows = [row];
        dialog.draftsOpen = true;
        dialog.open();
        tryVerify(() => dialog.opened);
        findChild(dialog, "review-drafts-list").currentIndex = 0;
        const preview = findChild(dialog, "review-draft-preview");
        tryCompare(preview, "text", "A only");
        verify(preview.readOnly);
        verify(dialog.draftLabel(row).includes(tc.url));
        verify(dialog.draftLabel(row).includes("d1"));
        compare(dialog.original, null);
        verify(!findChild(dialog, "review-draft-open-original").visible);
        verify(!findChild(dialog, "review-draft-reuse").visible);
        verify(!dialog.canSend);
        dialog.close();
    }

    function test_an_unconfirmed_reply_offers_a_read_before_another_post() {
        const dialog = createTemporaryQmlObject('import TodoCpp; ReviewDialog {}', host);
        dialog.section = "conversation";
        dialog.threadId = "d1";
        dialog.pendingReply = {id: "attempt", last: "15"};
        dialog.open();
        tryVerify(() => dialog.opened);
        const check = findChild(dialog, "review-reply-check");
        verify(check.visible);
        verify(dialog.needsCheck);
        verify(!dialog.canSend);
        dialog.ask("reply");
        verify(!findChild(dialog, "review-confirm").visible);
        dialog.pendingReply = {};
        verify(!dialog.needsCheck);
        verify(!check.visible);
        dialog.close();
    }

    function test_i_sets_the_focused_thread_aside_and_undo_brings_it_back() {
        const s = setUp(false);
        const p = s.panel;
        compare(AppController.mrThreadsBrief(s.task).count, 2);
        verify(findChild(p, "task-threads-title").text.indexOf(" · 2") > 0, "the count is in the head");
        verify(!findChild(p, "task-threads-ignored").visible, "nothing aside yet");
        tryVerify(() => item(p, 1) !== null, 1000);
        const reply = p.threads.findIndex(row => row.id === "d1");
        verify(reply >= 0);
        verify(open(p, reply).label.includes("ira"));
        verify(open(p, reply).label.includes("Retry-After"));
        verify(open(p, reply).label.includes(I18n.t("threads.onMe")));
        open(p, 0).forceActiveFocus();
        keyClick(Qt.Key_I);
        tryVerify(() => p.threads.length === 1, 1000, "i did not set the thread aside");
        compare(AppController.mrThreadsBrief(s.task).count, 1, "the card still counts it");
        compare(p.ignoredThreads.length, 1);
        const toggle = findChild(p, "task-threads-ignored");
        verify(toggle.visible);
        compare(toggle.text, I18n.t("threads.ignoredCount").arg(1) + " · " + I18n.t("threads.show"));
        tryVerify(() => open(p, 0) !== null && open(p, 0).activeFocus, 1000, "the keyboard left the list");
        AppController.undo();
        tryVerify(() => p.threads.length === 2, 1000, "undo did not bring it back");
        compare(p.ignoredThreads.length, 0);
    }

    function test_keyboard_menu_is_scoped_to_the_current_ticket() {
        const p = setUp(false).panel;
        const row = ready(p, 0);
        const waiting = AppController.mrWaitRows().length;
        verify(!findChild(p, "task-thread-menu"));
        row.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        tryVerify(() => !!p._threadMenu && p._threadMenu.opened);
        verify(p._threadMenu.fromKeyboard);
        compare(p._threadMenu.target.id, p.shown[0].id);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !p._threadMenu && !findChild(p, "task-thread-menu"));
        tryCompare(row, "activeFocus", true);
        keyClick(Qt.Key_Menu);
        tryVerify(() => !!p._threadMenu && p._threadMenu.opened);
        p.taskId = "";
        tryVerify(() => !p._threadMenu && !findChild(p, "task-thread-menu"));
        compare(AppController.mrWaitRows().length, waiting);
    }

    function test_middle_button_and_the_menu() {
        const s = setUp(false);
        const p = s.panel;
        tryVerify(() => item(p, 1) !== null, 1000);
        const opened = AppController.lastOpenedThreadUrlForTest();
        mouseClick(ready(p, 1), 20, 10, Qt.MiddleButton);
        tryVerify(() => p.threads.length === 1, 1000, "the middle button did not set it aside");
        compare(AppController.lastOpenedThreadUrlForTest(), opened, "the middle button opened the thread");

        verify(!findChild(p, "task-thread-menu"));
        // The menu: open, copy, then ignore.
        mouseClick(ready(p, 0), 20, 10, Qt.RightButton);
        const menu = findChild(p, "task-thread-menu");
        tryVerify(() => menu.opened, 1000, "no menu on a right click");
        compare(findChild(menu, "task-thread-menu-open").text, I18n.t("threads.menu.open").arg("GitLab"));
        compare(findChild(menu, "task-thread-menu-copy").text, I18n.t("threads.menu.copy"));
        const ignore = findChild(menu, "task-thread-menu-ignore");
        compare(ignore.text, I18n.t("threads.menu.ignore"));
        compare(ignore.keyText, I18n.t("threads.ignoreKeys"));
        ignore.triggered();
        menu.close();
        tryVerify(() => !p._threadMenu && !findChild(p, "task-thread-menu"));
        tryVerify(() => p.threads.length === 0, 1000, "the menu did not set it aside");
        verify(p.visible, "the block stays while something is aside");
        compare(AppController.mrWaitRows().length, 0, "nothing waits in the sidebar");

        // "показать": both dimmed, each with "вернуть".
        findChild(p, "task-threads-ignored-toggle").activated();
        tryVerify(() => item(p, 1) !== null, 1000);
        verify(findChild(item(p, 0), "task-thread-ignored-line").visible);
        findChild(item(p, 0), "task-thread-unignore-btn").activated();
        tryVerify(() => p.threads.length === 1, 1000, "вернуть did not bring it back");
        // The menu of a thread aside says the way back.
        mouseClick(ready(p, 1), 20, 10, Qt.RightButton);
        tryVerify(() => !!p._threadMenu && p._threadMenu.opened, 1000);
        compare(findChild(p._threadMenu, "task-thread-menu-ignore").text, I18n.t("threads.menu.unignore"));
        p._threadMenu.close();
    }

    function test_a_menu_cannot_ignore_a_reply_that_arrived_after_it_opened() {
        const p = setUp(false).panel;
        verify(!findChild(p, "task-thread-menu"));
        const index = p.threads.findIndex(row => row.id === "d1");
        verify(index >= 0);
        mouseClick(ready(p, index), 20, 10, Qt.RightButton);
        const menu = findChild(p, "task-thread-menu");
        tryVerify(() => menu.opened);
        const shown = menu.target;
        verify(AppController.setMrThreadsForTest("gitlab", tc.url, "Retry webhooks on 5xx", "fin", [], "fin", tc.threads(true)));
        tryVerify(() => p.threads.some(row => row.id === shown.id && row.last !== shown.last));
        p.toggleIgnore(shown, index, false);
        compare(p.ignoredThreads.length, 0);
        compare(p.threads.length, 2);
        menu.close();
    }

    function test_a_new_word_brings_the_thread_back() {
        const s = setUp(false);
        const p = s.panel;
        tryVerify(() => item(p, 0) !== null, 1000);
        verify(AppController.ignoreMrThread(tc.url, "d1"));
        tryVerify(() => p.threads.length === 1, 1000);
        // The same thread read again with nothing new: still aside.
        verify(AppController.setMrThreadsForTest("gitlab", tc.url, "Retry webhooks on 5xx", "fin", [], "fin", tc.threads(false)));
        compare(p.threads.length, 1);
        // Ira writes again.
        verify(AppController.setMrThreadsForTest("gitlab", tc.url, "Retry webhooks on 5xx", "fin", [], "fin", tc.threads(true)));
        tryVerify(() => p.threads.length === 2, 1000, "a new word did not bring it back");
        compare(p.ignoredThreads.length, 0);
    }

    function test_idiot_keys_on_a_thread_do_not_open_it_or_type() {
        const s = setUp(false);
        const p = s.panel;
        tryVerify(() => item(p, 1) !== null, 1000);
        open(p, 0).forceActiveFocus();
        keyClick(Qt.Key_J);
        verify(open(p, 1).activeFocus, "j walks the threads");
        keyClick(Qt.Key_Return);
        verify(AppController.lastOpenedThreadUrlForTest().indexOf(tc.url) === 0, "Return opens the thread");
        // i on the last thread: the keyboard goes to the one left, not out
        // of the list.
        keyClick(Qt.Key_I);
        tryVerify(() => p.threads.length === 1, 1000);
        tryVerify(() => open(p, 0) !== null && open(p, 0).activeFocus, 1000, "the keyboard left the list");
        // The keys are said in the thread's tip.
        compare(open(p, 0).tip, I18n.t("threads.keys").arg("GitLab"));
    }

    // «C · тише» (Redo-Sheet-Quiet): the threads that wait on me first, each
    // with the warning's dot; the ones I wait on folded to one quiet line,
    // "○ Ждёшь ответа в N тредах · последний — … назад", that lists them on a
    // click or Enter; j / k walk through the line too.
    function test_waiting_on_me_comes_first_theirs_folded() {
        const mine = JSON.stringify([
            { id: "d1", individual_note: false, notes: [
                { id: 301, type: "DiffNote", body: "Why 3?", author: { username: "ira" }, created_at: tc.hoursAgo(6),
                  system: false, resolvable: true, resolved: false, position: { new_path: "src/a.cpp", new_line: 3 } },
                { id: 302, type: "DiffNote", body: "Fixed", author: { username: "fin" }, created_at: tc.hoursAgo(5),
                  system: false, resolvable: true, resolved: false }] },
            { id: "d2", individual_note: false, notes: [
                { id: 401, type: "DiscussionNote", body: "#remind @fin", author: { username: "max" },
                  created_at: tc.hoursAgo(3), system: false, resolvable: true, resolved: false }] }]);
        verify(AppController.setMrThreadsForTest("gitlab", tc.url, "Retry webhooks on 5xx", "fin", [], "fin", mine));
        const id = AppController.addMrTaskForTest(tc.url, "Retry webhooks on 5xx");
        const p = createTemporaryQmlObject('import TodoCpp; TaskThreadsPanel { width: 380 }', host);
        p.taskId = id;
        tryVerify(() => p.threads.length === 2, 1000);
        compare(p.onMeCount, 1);
        compare(p.onThemCount, 1);
        compare(p.shown.length, 1, "the ones I wait on are not folded");
        compare(p.shown[0].wait, "me", "waiting on me is not first");
        tryVerify(() => item(p, 0) !== null, 1000);
        compare(String(findChild(item(p, 0), "task-thread-dot").color), String(Theme.warning));
        const head = findChild(p, "task-threads-group-them");
        verify(head && head.visible, "no «Ждёшь ответа» line");
        compare(findChild(head, "task-threads-group-title").text.indexOf(I18n.count(1, "threads.waitIn")), 0);
        verify(findChild(head, "task-threads-group-latest").text.length > 0, "no «последний — … назад»");
        tryVerify(() => head.y > item(p, 0).y, 1000, "theirs above mine");
        // j from mine onto the line, Enter lists theirs, j onto the first.
        open(p, 0).forceActiveFocus();
        keyClick(Qt.Key_J);
        const toggle = findChild(p, "task-threads-group-them-toggle");
        verify(toggle.activeFocus, "j did not reach the folded line");
        keyClick(Qt.Key_Return);
        verify(p.themOpen);
        tryVerify(() => item(p, 1) !== null, 1000, "theirs did not open");
        compare(p.shown[1].wait === "me", false);
        tryVerify(() => item(p, 1).y > head.y, 1000, "theirs not under their line");
        keyClick(Qt.Key_J);
        verify(open(p, 1).activeFocus, "j did not go on into theirs");
        keyClick(Qt.Key_K);
        verify(toggle.activeFocus, "k did not come back to the line");
        // A click folds them again.
        mouseClick(toggle);
        verify(!p.themOpen);
        compare(p.shown.length, 1);
    }
}
