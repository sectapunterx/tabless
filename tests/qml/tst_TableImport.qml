// Notes → Импорт → a table (dogfood 2026-10-23 #9): a table in plain text has
// its separator found, can be switched by hand, every row goes in as one
// table, and text with no table can still go in as it is.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TableImport"
    when: windowShown
    visible: true
    width: 900
    height: 700

    Item { id: host; anchors.fill: parent }

    function make() {
        const d = createTemporaryQmlObject('import TodoCpp; TableImportDialog { }', host);
        verify(d !== null);
        return d;
    }

    function test_narrow_file_options_and_manual_separator() {
        const d = make();
        d.width = Theme.px(308);
        d.preview = {kind:"text", name:"sample.log", canAttach:true, isTable:true, separator:"semicolon",
                     columns:2, rows:[["a","b"],["1","2"]], lines:2, matched:2, total:1};
        d.open();
        tryVerify(() => d.opened);
        waitForRendering(host);
        const automatic = findChild(d.contentItem, "table-import-sep-auto");
        compare(automatic.text, I18n.t("tableImport.sep.auto").arg(I18n.t("tableImport.sepShort.semicolon")));
        d.separator = "comma";
        compare(automatic.text, I18n.t("tableImport.sepShort.auto"));
        for (const name of ["skip", "collapse", "keep-original", "original-only"]) {
            const option = findChild(d, "table-import-" + name);
            tryVerify(() => option.visible && option.width > 0 && option.width <= d.availableWidth + 1, 1500, name);
        }
        keyClick(Qt.Key_Escape);
        tryVerify(() => !d.visible);
    }

    function test_table_target_changed_while_preview_was_open() {
        const note = AppController.newNote("Original target");
        try {
            const nv = createTemporaryQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host);
            const editor = findChild(nv, "notesEditor");
            nv.viewMode = "edit";
            AppController.copyToClipboard("key\tcount\nA\t3\nB\t4");
            nv.importTable("clipboard");
            const d = findChild(nv, "table-import");
            tryVerify(() => d.opened && d.isTable);
            verify(d.canInsert);
            d.intoCurrent = true;
            editor.text = "Concurrent change";
            d.run(false, false);
            verify(d.opened && !d.canInsert && !d.intoCurrent);
            compare(editor.text, "Concurrent change");
            d.close();
            nv._flushPending();
        } finally {
            AppController.deleteNote(note);
            AppController.clearPendingUndo();
        }
    }

    function test_a_log_with_pipes_becomes_a_table() {
        AppController.copyToClipboard("trace, build 4411\nslot | ue | cce\n1204 | 17 | 8\n1205 | 3 | 0\n-- end --\n");
        const d = make();
        d.openFor("clipboard", false);
        compare(d.preview.kind, "text");
        compare(d.preview.separator, "pipe");
        verify(d.isTable);
        compare(d.preview.columns, 3);
        compare(d.preview.skipped, 2);
        let got = "";
        d.imported.connect(function (md, into, title) { got = md; });
        d.run(false);
        verify(got.indexOf("| slot | ue | cce |") === 0, got);
        verify(got.indexOf("| 1205 | 3 | 0 |") > 0, got);
    }

    function test_clipboard_snapshot_survives_copy_and_changes_to_header() {
        AppController.copyToClipboard("AA;BB\n00;21\n");
        const d = make();
        d.openFor("clipboard", false);
        AppController.copyToClipboard("other;data\nbad;row\n");
        d.firstRowHeader = false;
        compare(d.preview.rows[1], ["AA", "BB"]);
        let got = "";
        d.imported.connect(function (md) { got = md; });
        d.run(false);
        verify(got.indexOf("| 00 | 21 |") > 0, got);
        verify(got.indexOf("bad") < 0);
    }

    function test_a_chosen_separator_and_letter_headers() {
        AppController.copyToClipboard("1;2;3\n4;5;6\n");
        const d = make();
        d.openFor("clipboard", false);
        compare(d.preview.separator, "semicolon");
        d.firstRowHeader = false;
        compare(d.preview.total, 2, "both lines are data rows");
        compare(d.preview.rows[0], ["A", "B", "C"]);
        d.separator = "comma";
        verify(!d.isTable, "no commas, no table");
        d.separator = "custom";
        d.custom = ";";
        verify(d.isTable);
    }

    function test_file_only_and_double_submit() {
        const d = make();
        let emitted = 0;
        let result = "";
        d.imported.connect(function (md) { ++emitted; result = md; });
        d.openFor(Qt.resolvedUrl("data/table.csv"), false);
        tryCompare(d, "loading", false);
        verify(d.preview.canAttach);
        d.run(false, true);
        d.run(false, true);
        tryVerify(() => emitted === 1);
        verify(result.startsWith("[table.csv](attachments/"));
        compare(result.split("\n").length, 1);
    }

    function test_large_clipboard_replays_only_the_latest_separator() {
        AppController.copyToClipboard("AA;BB\n" + "00;21\n".repeat(3000));
        const d = make();
        d.openFor("clipboard", false);
        d.separator = "comma";
        AppController.copyToClipboard("unrelated");
        tryCompare(d, "loading", false);
        verify(!d.isTable);
        d.separator = "semicolon";
        tryCompare(d, "loading", false);
        compare(d.preview.total, 3000);
        compare(d.preview.rows[1], ["00", "21"]);
        d.close();
    }

    function test_every_row_in_one_table() {
        let text = "";
        for (let i = 0; i < 1200; ++i) text += i + "\t" + (i * 2) + "\n";
        AppController.copyToClipboard(text);
        const d = make();
        d.openFor("clipboard", false);
        compare(d.preview.total, 1199);
        compare(d.preview.rows.length, 51, "the preview shows the header and 50 rows");
        let got = "";
        d.imported.connect(function (md) { got = md; });
        d.run(false);
        compare(got.split("\n").length, 1201, "header, rule and 1199 rows");
    }

    function test_text_without_a_table_goes_in_as_text() {
        AppController.copyToClipboard("Just a thought.\nNothing tabular.\n");
        const d = make();
        d.openFor("clipboard", false);
        verify(!d.isTable);
        verify(!findChild(d, "table-import-go").enabled);
        let got = "";
        d.imported.connect(function (md) { got = md; });
        d.run(true);
        compare(got, "Just a thought.\nNothing tabular.\n");
    }
}
