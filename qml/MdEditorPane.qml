pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "MarkdownSource.js" as Source
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// A markdown document, edited and previewed.
//
// NotesView grew one of these over a thousand lines, wired directly to
// `notesState`. Docs pages want the same thing pointed at a different document,
// so this is the part that does not care which: hand it a page id, it loads the
// body, debounces the writes and flushes on the way out.
//
// The debounce is the reason `flush()` is public. A caller that switches
// documents has to call it first, or the last keystrokes are still only in the
// text field and switching drops them — the failure NotesView already guards
// against on destruction, and the one every new caller rediscovers.
Item {
    id: root

    // The doc page being edited. Empty shows the placeholder.
    property string pageId: ""
    property string emptyText: ""

    // "edit", "split" or "live" (drawn, the block under the caret edited
    // in place — how Knowledge shows a page, DG-070).
    property string mode: "split"
    function linkAtPosition(pos) { return mdEditor.linkAtPosition(pos); }
    function openMarkdownTarget(link) {
        // The text editor uses the same link handling even outside split mode.
        previewHost.active = true;
        const preview = previewHost.item as MdView;
        preview._handleLink(link, 0);
    }
    function sourceLine() {
        return root.mode === "live" ? live.sourceLine() : mdEditor.lineAtPosition(area.selectionStart);
    }

    // Links to stored files into the page (a drop on Knowledge, KNOW-7).
    function insertRefs(refs) {
        if (root.mode === "live") live.insertRefs(refs);
        else area.insert(area.cursorPosition, refs);
    }
    // The caret into the page (IDIOT-KNOW-2): where it was, else at the end.
    function focusEditor() {
        if (root.pageId.length === 0) return;
        if (root.mode === "live") live.focusEnd();
        else area.forceActiveFocus();
    }
    // The page drawn, holding the keyboard with no block open (A4-4).
    function focusDocument() {
        if (root.pageId.length === 0) return;
        if (root.mode === "live") live.focusDocument();
        else area.forceActiveFocus();
    }
    function revealLine(line, hit) {
        if (!root.pageId || root.pageId !== root._loadedId) return;
        if (root.mode === "live") {
            if (hit && hit.column >= 0) live.revealSourceMatch(line, hit);
            else live.editLine(line, false);
            return;
        }
        area.forceActiveFocus();
        const pos = DesktopKeys.matchPosition(area.text, previewDoc.positionForLine(line), hit);
        if (pos < 0) return;
        area.cursorPosition = Math.min(pos, area.length);
        const box = area.positionToRectangle(area.cursorPosition);
        const flick = pageScroll.contentItem as Flickable;
        if (flick) flick.contentY = Math.max(0, Math.min(box.y - Theme.sp2xl, flick.contentHeight - pageScroll.availableHeight));
    }
    readonly property MdBlockEditor liveEditor: live
    // No head row (title, word count, mode chips): the page sits in the
    // Knowledge document, which has no toolbar (DG-071).
    property bool bare: false

    property bool _loading: false
    property bool _dirty: false
    // The page the text field actually holds. Writes go here, never to
    // `pageId`: by the time pageId has changed it names the page being opened,
    // and writing the old text there is how "+" used to overwrite a new page
    // with the previous one's unsaved draft — and lose it from the old page.
    property string _loadedId: ""
    property string _loadedOwner: ""
    property string _loadedTitle: ""
    property string _loadedBody: ""
    property string _loadedText: ""
    property bool _writing: false
    property var _pageCarets: new Map()

    function load() {
        root._loading = true;
        saveTimer.stop();
        const moved = root._loadedId !== root.pageId || root._loadedOwner !== AppController.activeProfileId;
        const version = live._loadVersion;
        if (moved) previewDoc.allowRemoteImages = false;
        if (moved && root._loadedId && root._loadedOwner && root.mode === "live") {
            const mark = live.caretMark();
            if (mark) root._pageCarets.set(JSON.stringify([root._loadedOwner, root._loadedId]), mark);
        }
        root._loadedId = root.pageId;
        root._loadedOwner = AppController.activeProfileId;
        const pages = AppController.docPages;
        const row = pages.indexOfId(root.pageId);
        root._loadedTitle = row < 0 ? "" : String(pages.data(pages.index(row, 0), pages.roleOf("title")) || "");
        const body = root.pageId.length > 0 ? AppController.docPageBody(root.pageId) : "";
        // The drawn page is switched with load(): a page whose text equals
        // the last one's kept that one's open block and undo (IDIOT-DOC-1).
        live.load(body);
        area.text = body;
        if (area.canUndo || area.canRedo) previewDoc.clearEditorHistory(area.textDocument);
        live.text = Qt.binding(() => area.text);
        if (moved && live._loadVersion === version) live.reload();
        if (moved && root._loadedId && root.mode === "live")
            live.restoreCaret(root._pageCarets.get(JSON.stringify([root._loadedOwner, root._loadedId])));
        root._loadedBody = body;
        root._loadedText = area.text;
        root._loading = false;
        root._dirty = false;
    }

    // What is saved: the drawn page keeps the text as it was written (line
    // endings, no-break spaces); the text field normalises it (KNOW-5).
    function _body() {
        return root.mode === "live" ? live.rawText : Source.withEdit(root._loadedBody, root._loadedText, area.text);
    }

    // Write now rather than in 250 ms. Called before anything that changes
    // which document is open, and on destruction. The block open in the drawn
    // page goes in first: its text reaches the field only on a 400 ms pause,
    // and a page switched sooner lost it (IDIOT-KNOW-1).
    function flush() {
        if (root._writing || root._loading) return;
        if (live) live.flush();
        saveTimer.stop();
        if (!root._dirty || !root._loadedId || root._loadedOwner !== AppController.activeProfileId) return;
        const mine = root._body();
        const current = AppController.docPageBody(root._loadedId);
        const changed = current !== root._loadedBody || AppController.docPages.indexOfId(root._loadedId) < 0;
        root._writing = true;
        try {
            if (changed) {
                if (mine !== current && mine !== root._loadedBody)
                    AppController.preserveEditorDraft(root._loadedOwner, root._loadedTitle, mine);
            } else {
                AppController.setDocPageBody(root._loadedId, mine);
                root._loadedBody = mine;
                root._loadedText = area.text;
            }
            root._dirty = false;
        } finally { root._writing = false; }
        if (changed && root._loadedId === root.pageId) root.load();
    }

    // A dataChanged may precede the live block's own 400 ms commit.
    // Collect it first and compare against the body this editor loaded.
    function refreshSource() {
        if (root._loading || root._writing || !root.pageId) return;
        if (root._loadedOwner !== AppController.activeProfileId || root._loadedId !== root.pageId) {
            root.load();
            return;
        }
        if (AppController.docPageBody(root.pageId) === root._loadedBody && AppController.docPages.indexOfId(root.pageId) >= 0)
            return;
        if (root.mode === "live") live.flush();
        if (root._dirty) root.flush();
        else root.load();
    }

    // Every way the open page changes — a click, "+", a new subpage, a delete —
    // goes through here, so the flush does not depend on each caller
    // remembering to do it first.
    onPageIdChanged: {
        root.flush();
        root.load();
    }
    Component.onCompleted: root.load()
    Component.onDestruction: root.flush()

    Connections {
        target: Qt.application
        function onAboutToQuit() {
            root.flush();
            AppController.flushSave();
        }
    }
    // An export or a search is about to read the whole profile.
    Connections {
        target: AppController
        function onFlushEditorsRequested() { root.flush() }
        // A profile switch announces itself here, before the pages are
        // swapped: the onModelReset below is too late to write (IDIOT-KNOW-1).
        function onAboutToChangeActiveNote() { root.flush() }
    }

    // The body may change under us — an undo, a profile switch, an import.
    property int _titleRev: 0
    Connections {
        target: AppController.docPages
        function onDataChanged() {
            root._titleRev++;
            root.refreshSource();
        }
        function onRowsInserted() { root._titleRev++ }
        function onRowsRemoved() { root._titleRev++ }
        function onModelReset() { root._titleRev++; root.refreshSource() }
    }

    Timer {
        id: saveTimer
        interval: 250
        onTriggered: root.flush()
    }

    Rectangle { anchors.fill: parent; color: Theme.bg }

    EmptyState {
        objectName: "md-editor-empty"
        anchors.centerIn: parent
        width: Math.min(parent.width - 2 * Theme.sp3xl, 420)
        visible: root.pageId.length === 0
        icon: "heap-08-docs"
        title: root.emptyText
    }

    ColumnLayout {
        anchors.fill: parent
        visible: root.pageId.length > 0
        spacing: 0

        // Head: the title of the page, and how it is being shown.
        Rectangle {
            visible: !root.bare
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.px(38)
            color: Theme.panel
            Rectangle {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: 1; color: Theme.border
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.sp2xl; anchors.rightMargin: Theme.spLg
                spacing: Theme.spMd
                Text {
                    objectName: "docpage-title"
                    // Reads `_titleRev` so a rename re-evaluates it: m.data()
                    // is a call, not a binding QML can watch, and the head
                    // kept the old title after every rename.
                    textFormat: Text.PlainText
                    text: {
                        if (root._titleRev < 0) return "";
                        const m = AppController.docPages;
                        const r = m.roleOf("title");
                        const at = m.indexOfId(root.pageId);
                        return (at >= 0 && r >= 0) ? String(m.data(m.index(at, 0), r)) : "";
                    }
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Text {
                    // Words, not characters: the number anybody writing a
                    // document actually wants.
                    textFormat: Text.PlainText
                    text: {
                        if (!visible || root.bare) return "";
                        const saved = root._loadedText.trim();
                        return I18n.t("docs.words").arg(saved ? saved.split(/\s+/).length : 0);
                    }
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
                Repeater {
                    model: ["edit", "split"]
                    delegate: Rectangle {
                        id: modeChip
                        required property var modelData
                        objectName: "docpage-mode-" + modelData
                        implicitWidth: Math.max(Theme.px(44), modeLabel.implicitWidth + 2 * Theme.spSm)
                        implicitHeight: Theme.px(24)
                        radius: Theme.radiusSm
                        color: root.mode === modelData ? Theme.withAlpha(Theme.accent, 0.18)
                             : modeMA.hovered ? Theme.panel3 : "transparent"
                        border.color: root.mode === modelData ? Theme.accent : Theme.border
                        border.width: 1
                        Text {
                            id: modeLabel
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: I18n.t("docs.mode." + modeChip.modelData)
                            color: root.mode === modeChip.modelData ? Theme.text : Theme.textDim
                            font.pixelSize: Theme.fsXs
                        }
                        ClickArea {
                            id: modeMA
                            label: I18n.t("docs.mode." + modeChip.modelData)
                            role: Accessible.RadioButton
                            checkable: true
                            checked: root.mode === modeChip.modelData
                            showTip: false
                            onActivated: root.mode = modeChip.modelData
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            QQC.ScrollView {
                id: pageScroll
                visible: root.mode !== "live"
                // Equal preferred widths and both filling: that is what splits
                // a RowLayout down the middle. Sizing one half to parent.width
                // instead leaves the other at zero, which looks exactly like
                // the preview failing to render.
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                clip: true
                QQC.ScrollBar.vertical: ThinScrollBar { cue: true }

                QQC.TextArea {
                    id: area
                    QQC.ContextMenu.menu: TextEditMenu {
                        editor: area
                        markdown: root
                        markdownDocument: root._loadedId
                        onAboutToShow: attachmentId = DesktopKeys.attachmentAt(area)
                    }
                    PointHandler {
                        acceptedButtons: Qt.RightButton
                        onActiveChanged: {
                            if (active && area.selectionStart === area.selectionEnd)
                                area.cursorPosition = area.positionAt(point.position.x, point.position.y);
                        }
                    }
                    objectName: "docpage-text"
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsMd
                    leftPadding: Theme.sp2xl; rightPadding: Theme.sp2xl; topPadding: Theme.spXl
                    background: Rectangle { color: Theme.bg }
                    onTextChanged: {
                        if (root._loading) return;
                        root._dirty = true;
                        saveTimer.restart();
                    }
                    Keys.priority: Keys.BeforeItem
                    // The same keyboard as the notes editor: list
                    // continuation, Tab, the formatting keys — and Ctrl+K is a
                    // link here, not the command palette.
                    Keys.onShortcutOverride: (event) => {
                        if (!area.inputMethodComposing && mdEditor.claimsShortcut(event.key, event.modifiers)) event.accepted = true;
                    }
                    Keys.onPressed: (event) => {
                        if (area.inputMethodComposing) return;
                        if (DesktopKeys.pageByKey(pageScroll.contentItem as Flickable, event, area)
                                || DesktopKeys.atEdge(area, event)) return;
                        // Nothing left to undo in the text: the key belongs to
                        // the app's undo (a deleted page, a move).
                        if (event.matches(StandardKey.Undo) && !area.canUndo && AppController.hasPendingUndo) {
                            AppController.undoPastDocument();
                            event.accepted = true;
                            return;
                        }
                        if (event.matches(StandardKey.Redo) && !area.canRedo && AppController.canRedo) {
                            AppController.redo();
                            event.accepted = true;
                            return;
                        }
                        // Tab indents, so the way out is Esc (back to what
                        // came before — the page tree) or Ctrl+Tab / F6,
                        // with Shift for backwards (SHELL-18).
                        const mods = event.modifiers & ~Qt.KeypadModifier;
                        const leaveBack = event.key === Qt.Key_Escape && mods === Qt.NoModifier;
                        const ctrlTab = (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
                                        && (mods & Qt.ControlModifier);
                        // Main handles custom bindings. Release F6 when its default was changed or cleared.
                        const f6 = event.key === Qt.Key_F6 && (mods & ~Qt.ShiftModifier) === Qt.NoModifier
                                && ((mods & Qt.ShiftModifier) ? AppController.shortcutFor("region.prev") === "Shift+F6"
                                                              : AppController.shortcutFor("region.next") === "F6");
                        if (leaveBack || ctrlTab || f6) {
                            const back = leaveBack || event.key === Qt.Key_Backtab || (mods & Qt.ShiftModifier);
                            const next = area.nextItemInFocusChain(!back);
                            if (next) next.forceActiveFocus(back ? Qt.BacktabFocusReason : Qt.TabFocusReason);
                            event.accepted = true;
                            return;
                        }
                        mdEditor.setSelection(area.selectionStart, area.selectionEnd);
                        if (mdEditor.handleKey(event.key, event.modifiers)) event.accepted = true;
                    }
                }
            }

            // The page drawn; its edits go through the text field, which
            // keeps the debounce and the flush.
            MdBlockEditor {
                id: live
                objectName: "docpage-live"
                headingRules: false
                noteType: true
                wikiTargets: live.visible && area.text.indexOf("[[") >= 0 ? AppController.wikiTargets(area.text, false) : ({})
                visible: root.mode === "live"
                Layout.fillWidth: true
                Layout.fillHeight: true
                text: area.text
                typeToEdit: true
                attachOnPaste: true
                onEdited: (t) => { if (t !== area.text) area.text = t; }
                onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
            }

            Rectangle {
                visible: root.mode === "split"
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: Theme.border
            }

            Loader {
                id: previewHost
                active: false
                visible: root.mode === "split"
                onVisibleChanged: if (visible) active = true
                Component.onCompleted: if (visible) active = true
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                sourceComponent: MdView {
                    objectName: "docpage-preview"
                    linkDocument: root._loadedId
                    document: previewDoc
                    scrollCue: true
                    // A tick in the preview is one undo step in the editor.
                    editorDocument: area.textDocument
                    onSourceRequested: (line) => {
                        area.forceActiveFocus();
                        area.cursorPosition = previewDoc.positionForLine(line);
                    }
                    onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
                }
            }
        }
    }

    // A [[link]], #TICKET or @person clicked in the preview. The page does not
    // know what a note or a task is; the view it sits in does.
    signal internalLinkActivated(string kind, string target)

    MarkdownEditorController {
        id: mdEditor
        target: area.textDocument
        cursorPosition: area.cursorPosition
        selectionStart: area.selectionStart
        selectionEnd: area.selectionEnd
        onSelectionRequested: (start, end) => {
            if (start === end) area.cursorPosition = start;
            else area.select(start, end);
        }
    }

    MdDocument {
        id: previewDoc
        // Keep source navigation available in plain text. positionForLine()
        // parses on demand there; only the split view needs a second live tree.
        live: previewHost.visible && !root._loading
        text: area.text
        allowRemoteImages: false
        // Relative image paths resolve here; absolute local paths work anywhere.
        imageBaseDir: AppController.dataDir + "/attachments"
        palette: Theme.mdPalette
        ticketTitles: previewHost.active ? AppController.taskTitles : ({})
    }
}
