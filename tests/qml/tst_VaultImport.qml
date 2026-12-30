import QtQuick
import QtTest
import TodoCpp

TestCase {
    name: "VaultImport"
    when: windowShown
    visible: true
    width: 900
    height: 700

    Item { id: host; anchors.fill: parent }

    function make() {
        const dialog = createTemporaryQmlObject('import TodoCpp; VaultImportDialog { }', host);
        dialog.openFor(Qt.resolvedUrl("data/vault"));
        tryCompare(dialog, "opened", true);
        tryCompare(dialog, "reading", false);
        tryCompare(dialog, "selectedCount", 2);
        return dialog;
    }

    // The filter changes which buttons the Flow lays out. Their initial
    // positions overlap until the next frame, even when they have a width.
    function pressAction(button) {
        tryVerify(() => button && button.visible && button.enabled && button.width > 0 && button.height > 0);
        waitForPolish(button.parent);
        waitForRendering(button, 250);
        waitForPolish(button.parent);
        let clicks = 0;
        function countClick() { ++clicks; }
        button.clicked.connect(countClick);
        mouseClick(button, button.width / 2, button.height / 2);
        button.clicked.disconnect(countClick);
        compare(clicks, 1, button.objectName);
    }

    function test_fileNavigationAndSelectionStaySeparate() {
        const d = make();
        const filter = findChild(d.contentItem, "vault-import-search");
        const list = findChild(d.contentItem, "vault-import-files");
        tryCompare(filter, "activeFocus", true);
        keyClick(Qt.Key_Down);
        tryCompare(list, "activeFocus", true);
        keyClick(Qt.Key_End);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Home);
        compare(list.currentIndex, 0);
        keyClick(Qt.Key_PageDown);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_PageUp);
        compare(list.currentIndex, 0);
        compare(d.selectedCount, 2);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Return);
        compare(d.selectedCount, 1);
        verify(!d.submitted);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "visible", false);
    }

    function test_select_all_respects_visible_files_and_filter_text() {
        const d = make();
        const filter = findChild(d.contentItem, "vault-import-search");
        const list = findChild(d.contentItem, "vault-import-files");
        tryCompare(filter, "activeFocus", true);
        d.choose("none", "");
        compare(d.selectedCount, 0);
        filter.text = "other/";
        tryCompare(list, "count", 1);
        keySequence(StandardKey.SelectAll);
        compare(filter.selectedText, "other/");
        compare(d.selectedCount, 0);
        keyClick(Qt.Key_Down);
        tryCompare(list, "activeFocus", true);
        keySequence(StandardKey.SelectAll);
        compare(d.selectedCount, 1);
        verify(list.currentItem.entry.checked);
        keyClick(Qt.Key_Escape);
        tryCompare(filter, "text", "");
        compare(d.selectedCount, 1);
        verify(!d.submitted);
        d.close();
    }

    function test_closeDiscardsChoicesWithoutSubmitting() {
        const d = make();
        const close = findChild(d.header, "vault-import-close");
        tryVerify(() => close && close.visible && close.enabled);
        waitForPolish(close);
        waitForRendering(close, 250);
        mouseClick(close);
        tryCompare(d, "visible", false);
        verify(!d.submitted);
    }

    function test_filterAndEscapeDoNotSubmit() {
        const d = make();
        const filter = findChild(d.contentItem, "vault-import-search");
        const list = findChild(d.contentItem, "vault-import-files");
        const go = findChild(d.footer, "vault-import-go");
        tryCompare(filter, "activeFocus", true);
        filter.text = "other/";
        tryCompare(list, "count", 1);
        tryVerify(() => list.currentItem && list.currentItem.entry.path === "Other/Run.md");
        filter.text = "work/";
        tryVerify(() => list.currentItem && list.currentItem.entry.path === "Work/Run.md");
        compare(d.selectedCount, 2);
        keyClick(Qt.Key_Return);
        tryCompare(list, "activeFocus", true);
        keyClick(Qt.Key_Space);
        compare(d.selectedCount, 1);
        compare(d.choices.checklistItems, 0);
        keyClick(Qt.Key_Escape);
        tryCompare(filter, "text", "");
        verify(d.visible && !d.submitted);
        pressAction(findChild(d.contentItem, "vault-import-none"));
        compare(d.selectedCount, 0);
        verify(!go.enabled);
        d.run();
        verify(!d.submitted);
        pressAction(findChild(d.contentItem, "vault-import-all"));
        compare(d.selectedCount, 2);
        verify(go.enabled);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "visible", false);
    }

    function test_choosing_a_team_dismisses_its_old_file_selection_and_report() {
        const owner = AppController.activeProfileId;
        const d = make();
        const request = d.request;
        const copy = AppController.duplicateProfile(owner, "Other notebook");
        verify(copy && copy !== owner);
        try {
            tryCompare(d, "visible", false);
            compare(d.request, "");
            compare(AppController.confirmVaultImport(request, false), "");
            d.showReport({ profileId: owner, folder: "private-path", skippedFiles: ["first.md"] });
            verify(!d.visible);
            AppController.activeProfileId = owner;
            compare(AppController.confirmVaultImport(request, false), "");
            d.showReport({ profileId: owner, folder: "private-path", skippedFiles: ["first.md"] });
            tryCompare(d, "opened", true);
            compare(d.summary.folder, "private-path");
            AppController.activeProfileId = copy;
            tryCompare(d, "visible", false);
            compare(d.summary.folder || "", "");
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(copy);
        }
    }

    function test_onlyMatchesConfirmsOneProject() {
        const d = make();
        const filter = findChild(d.contentItem, "vault-import-search");
        const group = findChild(d.contentItem, "vault-import-group");
        const go = findChild(d.footer, "vault-import-go");
        let completed = null;
        d.imported.connect(result => { completed = result; });
        filter.text = "work/";
        const only = findChild(d.contentItem, "vault-import-only");
        const summary = findChild(d.contentItem, "vault-import-summary");
        const hidden = I18n.t("notes.vault.outsideFilter").arg(1);
        verify(summary.text.indexOf(hidden) >= 0);
        pressAction(only);
        compare(d.selectedCount, 1);
        verify(summary.text.indexOf(hidden) < 0);
        compare(d.choices.checklistItems, 1);
        filter.text = "other/";
        pressAction(group);
        compare(d.selectedCount, 2);
        pressAction(group);
        compare(d.selectedCount, 1);
        compare(d.choices.checklistItems, 1);
        filter.clear();
        pressAction(go);
        tryVerify(() => completed !== null);
        compare(completed.imported, 1);
        compare(completed.checklistItems, 1);
        compare(completed.tasksMade, 0);
        AppController.undo();
    }
}
