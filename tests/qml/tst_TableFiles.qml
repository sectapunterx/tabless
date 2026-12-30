// Tables and text files (APP-315): a .csv pasted into a note is its table,
// the file linked under it; a .csv / .log attached opens in the app.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TableFiles"
    when: windowShown
    visible: true
    width: 1100
    height: 760

    Item { id: host; anchors.fill: parent }
    readonly property url csvFile: Qt.resolvedUrl("data/table.csv")
    readonly property url logFile: Qt.resolvedUrl("data/run.log")

    function test_a_csv_pasted_into_text_is_its_table() {
        const added = AppController.importAttachments([tc.csvFile], true);
        compare(added.length, 1);
        const ref = String(added[0].ref);
        verify(ref.startsWith("| name | city | note |\n| --- | --- | --- |\n| Алёна | Москва | line one line two |"), ref);
        verify(ref.indexOf("| Bob | Paris | says \"hi\" |") > 0, ref);
        verify(ref.indexOf("](attachments/") > 0, "the file is not linked under the table: " + ref);
    }

    function test_a_csv_opens_in_the_app() {
        const id = AppController.importAttachments([tc.csvFile], false)[0].id;
        compare(AppController.openAttachment(id, false), "view");
        const p = AppController.attachmentPreview(id);
        compare(p.kind, "table");
        compare(p.sheets.length, 1);
        compare(p.sheets[0].rows.length, 3);
        compare(p.sheets[0].columns, 3);
        compare(p.sheets[0].rows[1][2], "line one\nline two");

        const chips = createTemporaryQmlObject('import TodoCpp; AttachmentChips { model: [] }', host);
        chips.open(id, "table.csv");
        const viewer = chips._viewer;
        verify(viewer !== null, "no viewer");
        tryCompare(viewer, "opened", true);
        const grid = findChild(viewer.contentItem, "file-viewer-grid");
        verify(grid !== null);
        tryCompare(grid, "count", 3);
        verify(viewer.height < viewer.parent.height * 0.75, "a three-row sheet should not fill the screen");
        tryVerify(() => grid.itemAtIndex(0) && Math.abs(grid.itemAtIndex(0).width - grid.width) <= 1);
        const frame = viewer.height;
        viewer.selectCell(1, 2, 0);
        tryCompare(viewer, "cellText", "line one\nline two");
        compare(viewer.height, frame);
        tryVerify(() => grid.height > 0 && grid.indexAt(15, grid.contentY + grid.height / 2) >= 0);
        viewer.close();
    }

    function test_ctrl_f_finds_the_matching_cell_and_the_arrow_moves_to_its_neighbour() {
        const id = AppController.importAttachments([tc.csvFile], false)[0].id;
        const viewer = createTemporaryQmlObject('import TodoCpp; FileViewerDialog {}', host);
        viewer.show(id, "table.csv");
        tryCompare(viewer, "opened", true);
        tryCompare(viewer, "isTable", true);
        const grid = findChild(viewer.contentItem, "file-viewer-grid");
        grid.forceActiveFocus();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const bar = findChild(viewer.contentItem, "file-find-bar");
        tryCompare(bar, "visible", true);
        const field = findChild(bar, "note-find-field");
        field.text = "paris";
        tryCompare(viewer, "cellText", "Paris");
        compare(bar.totalMatches, 1);
        keyClick(Qt.Key_Escape);
        tryCompare(grid, "activeFocus", true);
        verify(viewer.opened);
        keyClick(Qt.Key_Left);
        tryCompare(viewer, "cellText", "Bob");
        viewer.close();
    }

    function test_cell_right_click_copies_the_picked_cell_and_escape_dismisses_one_layer() {
        const id = AppController.importAttachments([tc.csvFile], false)[0].id;
        const viewer = createTemporaryQmlObject('import TodoCpp; FileViewerDialog {}', host);
        viewer.show(id, "table.csv");
        tryCompare(viewer, "opened", true);
        tryCompare(viewer, "isTable", true);
        const grid = findChild(viewer.contentItem, "file-viewer-grid");
        const menu = findChild(grid, "file-cell-menu");
        verify(menu !== null);
        let closed = 0;
        menu.closed.connect(() => ++closed);
        tryCompare(grid, "count", 3);
        // The asynchronous preview can publish the model before ListView
        // has positioned its rows. Hit the visible cell, including on Qt 6.9.
        tryCompare(viewer, "opacity", 1);
        tryVerify(() => {
            const row = grid.itemAtIndex(2);
            return row && row.visible && row.height > 0 && row.y > 0
                && grid.indexAt(20, row.y + row.height / 2) === 2;
        });
        const row = grid.itemAtIndex(2);
        mouseClick(row, 20, Math.round(row.height / 2), Qt.RightButton);
        tryCompare(menu, "opened", true);
        compare(viewer.cellText, "Bob");
        verify(findChild(menu, "attachment-menu-reveal").enabled);
        findChild(menu, "file-cell-menu-copy").triggered();
        compare(AppController.clipboardPlainText(), "Bob");
        menu.close();
        grid.forceActiveFocus();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const findBar = findChild(viewer.contentItem, "file-find-bar");
        tryCompare(findBar, "visible", true);
        tryCompare(viewer, "reading", false);
        grid.forceActiveFocus();
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        compare(closed, 2);
        verify(findBar.visible && viewer.opened);
        grid.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        tryCompare(findBar, "visible", false);
        verify(viewer.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(viewer, "visible", false);
    }

    function test_incident_reopens_the_original_record_at_the_selected_column() {
        const id = AppController.importAttachments([tc.logFile], false)[0].id;
        const chips = createTemporaryQmlObject('import TodoCpp; AttachmentChips { model: [] }', host);
        chips.open(id, "run.log");
        const viewer = chips._viewer;
        tryCompare(viewer, "opened", true);
        tryCompare(viewer, "reading", false);
        const body = findChild(viewer.contentItem, "file-viewer-text");
        const at = body.text.indexOf("ERROR src/a.cc:12");
        verify(at > 0);
        body.select(at, at + "ERROR src/a.cc:12".length);
        viewer.createIncident();
        tryCompare(viewer, "opened", false);
        const result = AppController.noteBody(AppController.activeNoteId);
        const link = result.match(/attachments\/[^)]+#L\d+C\d+/);
        verify(link !== null, result);
        verify(chips.openLink(link[0], () => result));
        tryCompare(viewer, "opened", true);
        tryCompare(viewer, "reading", false);
        // The caret reaches the source before the deferred line selection.
        tryVerify(() => body.selectedText.startsWith("ERROR src/a.cc:12"));
        compare(body.selectionStart, at);
        compare(viewer.displayName, "run.log");
        viewer.close();
        tryCompare(viewer, "visible", false);
        verify(chips.openLink(link[0], () => "[wrong.txt](" + link[0] + ")"));
        tryCompare(viewer, "opened", true);
        compare(viewer.displayName, id, "a changed label must not hide the original extension");
        viewer.close();
        AppController.undo();
    }

    function test_find_again_in_a_log_after_closing_search() {
        const id = AppController.importAttachments([tc.logFile], false)[0].id;
        const viewer = createTemporaryQmlObject('import TodoCpp; FileViewerDialog {}', host);
        viewer.show(id, "run.log");
        tryCompare(viewer, "opened", true);
        tryCompare(viewer, "reading", false);
        const area = findChild(viewer.contentItem, "file-viewer-text");
        const bar = findChild(viewer.contentItem, "file-find-bar");
        const field = findChild(bar, "note-find-field");
        const find = findChild(viewer.header, "file-viewer-find");
        const height = viewer.height;
        verify(height < viewer.parent.height * 0.8, "two lines should not fill the screen");
        area.select(0, 4);
        mouseClick(find);
        tryCompare(field, "activeFocus", true);
        tryCompare(bar, "totalMatches", 2);
        compare(bar.ordinal, 0);
        compare(viewer.height, height);
        keyClick(Qt.Key_Escape);
        tryCompare(area, "activeFocus", true);
        compare(area.selectedText, "2026");
        keySequence(StandardKey.FindNext);
        tryCompare(bar, "ordinal", 1);
        tryCompare(field, "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(area, "activeFocus", true);
        compare(area.selectionStart, area.text.lastIndexOf("2026"));
        keySequence(StandardKey.FindPrevious);
        tryCompare(bar, "ordinal", 0);
        keyClick(Qt.Key_Escape);
        tryCompare(area, "activeFocus", true);
        compare(area.selectionStart, 0);
        const at = area.text.indexOf("ERROR");
        area.select(at, at + 5);
        keySequence(StandardKey.FindNext);
        tryCompare(field, "text", "ERROR");
        tryCompare(bar, "totalMatches", 1);
        keyClick(Qt.Key_Escape);
        tryCompare(area, "activeFocus", true);
        compare(area.selectionStart, at);
        keyClick(Qt.Key_Escape);
        tryCompare(viewer, "visible", false);
    }

    function test_a_log_opens_as_a_log() {
        const ref = AppController.importAttachments([tc.logFile], true)[0].ref;
        verify(ref.startsWith("```log\n2026-10-14"));
        verify(ref.includes("\n```\n\n[run.log](attachments/"));
        const id = AppController.importAttachments([tc.logFile], false)[0].id;
        compare(AppController.openAttachment(id, false), "view");
        const p = AppController.attachmentPreview(id);
        compare(p.kind, "text");
        compare(p.language, "log");
        verify(String(p.text).indexOf("ERROR src/a.cc:12") > 0);
    }
}
