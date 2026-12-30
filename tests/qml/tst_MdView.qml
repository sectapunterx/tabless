// The rendered markdown view (qml/MdView.qml).
//
// The model is covered thoroughly in C++; what only a running scene can show
// is that each row type actually reaches its delegate and draws something.
// That is not hypothetical: the first version of this file declared its row
// components at the view level, where the delegate's id is out of scope, and
// every row rendered as an empty frame — correct model, nothing on screen.
// These tests fail if that happens again.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "MdView"
    when: windowShown
    visible: true
    width: 800
    height: 600

    MdDocument {
        id: doc
        palette: ({ "text": "#ffffff", "link": "#4488ff" })
    }

    // One view for the whole case. A ListView populates asynchronously, so
    // every assertion below polls rather than reading once — a fresh view per
    // test would as often be read before it had drawn anything.
    MdView {
        id: view
        anchors.fill: parent
        document: doc
    }

    function showMarkdown(markdown) {
        doc.text = markdown;
        doc.flush();
        wait(30);
    }

    // Delegates that draw something carry an objectName, so a test can ask
    // what the view actually built rather than what the model holds.
    function delegateNames() {
        const names = [];
        function walk(item) {
            if (!item)
                return;
            if (item.objectName && item.objectName.indexOf("md") === 0)
                names.push(item.objectName);
            const kids = item.children || [];
            for (let i = 0; i < kids.length; ++i)
                walk(kids[i]);
        }
        walk(view.contentItem);
        return names;
    }

    function builtOne(name) {
        return delegateNames().indexOf(name) >= 0;
    }

    function test_rows_reach_their_delegates_data() {
        return [
            { tag: "heading",   md: "# A heading\n",                     name: "mdHeading" },
            { tag: "paragraph", md: "just a paragraph\n",                name: "mdParagraph" },
            { tag: "code",      md: "```cpp\nint x = 1;\n```\n",         name: "mdCodeBody" },
            { tag: "table",     md: "| a | b |\n|---|---|\n| 1 | 2 |\n", name: "mdTable" },
            { tag: "rule",      md: "text\n\n---\n\nmore\n",             name: "mdRule" },
            { tag: "callout",   md: "> [!NOTE] Title\n> body\n",         name: "mdCallout" },
            { tag: "task",      md: "- [ ] a task\n",                    name: "mdTaskBox" },
            { tag: "bullet",    md: "- an item\n",                       name: "mdMarker" },
            { tag: "math",      md: "$$\nx^2\n$$\n",                     name: "mdMath" },
            { tag: "footnote",  md: "ref[^a]\n\n[^a]: the note\n",       name: "mdFootnoteDef" },
        ];
    }

    function test_rows_reach_their_delegates(data) {
        showMarkdown(data.md);
        verify(view.count > 0, "no rows for: " + data.md);
        tryVerify(function () { return builtOne(data.name); }, 3000,
                  "expected " + data.name + ", built: [" + delegateNames().join(", ") + "]");
    }

    // Text has to arrive in the delegate, not just a frame around it. An empty
    // string here is the exact symptom of the scoping bug described above.
    function test_text_reaches_the_delegate() {
        showMarkdown("# Visible heading\n\nA visible paragraph.\n");
        tryVerify(function () { return builtOne("mdHeading"); }, 3000);

        let found = "";
        function walk(item) {
            if (!item)
                return;
            if (item.objectName === "mdHeading")
                found = item.text;
            const kids = item.children || [];
            for (let i = 0; i < kids.length; ++i)
                walk(kids[i]);
        }
        walk(view.contentItem);
        verify(found.indexOf("Visible heading") >= 0, "heading delegate rendered: '" + found + "'");
    }

    function test_heading_table_and_footnote_links_offer_the_same_keyboard_menu() {
        const base = "https://docs.example.invalid/";
        const longCell = "gateway".repeat(36);
        const body = "# [Heading](" + base + "heading)\n\n"
            + "| A | B |\n|---|---|\n| " + longCell + " | [Cell](" + base + "cell) |\n\n"
            + "Reference[^a]\n\n[^a]: [Source](" + base + "source)\n";
        const findStop = function(node, label) {
            if (node.objectName === "mdLinkStop" && node.label === label) return node;
            for (const child of node.children || []) {
                const match = findStop(child, label);
                if (match) return match;
            }
            return null;
        };
        view.clickToEdit = true;
        try {
            showMarkdown(body);
            for (const label of ["Heading", "Cell", "Source"]) {
                tryVerify(() => !!findStop(view.contentItem, label), 3000, label);
                const stop = findStop(view.contentItem, label);
                stop.forceActiveFocus(Qt.TabFocusReason);
                tryCompare(stop, "activeFocus", true);
                if (label === "Cell") {
                    const table = findChild(view, "mdTable");
                    const at = stop.mapToItem(table, 0, 0);
                    verify(at.x >= -1 && at.x + stop.width <= table.width + 1);
                }
                keyClick(Qt.Key_F10, Qt.ShiftModifier);
                const menu = findChild(view, "md-link-menu");
                verify(!!menu);
                tryCompare(menu, "opened", true);
                compare(menu._address, base + label.toLowerCase());
                keyClick(Qt.Key_Escape);
                tryCompare(menu, "visible", false);
            }
            compare(doc.text, body);
        } finally {
            view.clickToEdit = false;
        }
    }

    // A remote image must not become an <img> the scene would fetch. heap
    // states it makes no network requests of its own, and an image in a note
    // would make one to a host the note's author picked.
    function test_remote_image_is_not_loaded_until_allowed() {
        doc.allowRemoteImages = false;
        showMarkdown("![alt](https://example.invalid/pixel.png)\n");
        tryVerify(function () { return builtOne("mdRemoteImage"); }, 3000,
                  "expected a placeholder, built: [" + delegateNames().join(", ") + "]");
        verify(!builtOne("mdImage"), "a remote image was loaded");
    }

    function test_local_image_renders() {
        const files = AppController.importAttachments([Qt.resolvedUrl("data/small-shot.png")], false);
        compare(files.length, 1);
        const before = doc.imageBaseDir;
        try {
            doc.imageBaseDir = AppController.dataDir + "/attachments";
            showMarkdown("![alt](attachments/" + files[0].id + ")\n");
            tryVerify(function () { return builtOne("mdImage"); }, 3000,
                      "built: [" + delegateNames().join(", ") + "]");
            const image = findChild(view, "mdImage");
            tryCompare(image, "status", Image.Ready);
            verify(image.implicitWidth > 0 && image.implicitHeight > 0);
        } finally {
            showMarkdown("");
            doc.imageBaseDir = before;
        }
    }

    // Rows map back to the lines they came from, which is what a click on a
    // rendered block uses to move the caret.
    function test_rows_map_back_to_source_lines() {
        showMarkdown("# One\n\npara\n\n- item\n");
        compare(doc.firstLineOfRow(0), 0);
        compare(doc.firstLineOfRow(1), 2);
        compare(doc.rowForLine(2), 1);
        compare(doc.lineForPosition(0), 0);
        compare(doc.positionForLine(2), 7);
    }

    // ── Checkbox write-back ─────────────────────────────────────────
    // Ticking a box rewrites exactly one character of the note. Anything
    // wider than that would be an edit the reader did not ask for.
    function test_checkbox_toggle_changes_one_character() {
        showMarkdown("- [ ] open
- [x] done
");

        const open = doc.taskToggleForRow(0);
        compare(open.from, " ");
        compare(open.to, "x");
        compare(doc.text.charAt(open.position), " ");

        const done = doc.taskToggleForRow(1);
        compare(done.from, "x");
        compare(done.to, " ");
        compare(doc.text.charAt(done.position), "x");
        verify(done.position !== open.position);
    }

    function test_checkbox_toggle_is_refused_for_non_tasks() {
        showMarkdown("- a plain item

and a paragraph
");
        const edit = doc.taskToggleForRow(0);
        verify(edit.position === undefined, "a plain list item offered a toggle");
        verify(doc.taskToggleForRow(1).position === undefined);
        verify(doc.taskToggleForRow(99).position === undefined);
    }

    function test_checkbox_toggle_survives_multi_byte_text() {
        // Byte offsets and cursor positions diverge as soon as the note holds
        // non-ASCII; a task under such a line is where that goes wrong.
        showMarkdown("# Заголовок 🙂

- [ ] задача
");
        const edit = doc.taskToggleForRow(1);
        compare(doc.text.charAt(edit.position), " ");
        compare(edit.to, "x");
    }

    // An empty note draws nothing a reader can see. The model still covers the
    // document — one blank row for the one empty line — so that every line maps
    // to something; that row has no delegate content of its own.
    function test_empty_document_draws_nothing() {
        showMarkdown("");
        wait(50);
        const names = delegateNames();
        verify(names.length === 0 || names.every(function (n) { return n === "mdBlank"; }),
               "built: [" + names.join(", ") + "]");
    }
}
