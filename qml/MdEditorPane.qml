import QtQuick
import "DesktopKeys.js" as DesktopKeys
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

    // "edit", "split" or "live" (rich live-preview via unified MdLivePreview
    // + MdTableEditor + MarkdownEditorController).
    property string mode: "split"

    // Links to stored files into the page (a drop on Knowledge, KNOW-7).
    function insertRefs(refs) {
        area.insert(area.cursorPosition, refs);
    }
    // The caret into the page (IDIOT-KNOW-2): if already editing, leave the
    // caret where it was (avoid clobbering an explicit editLine() jump).
    function focusEditor() {
        if (root.pageId.length === 0) return;
        if (area.activeFocus) return;
        if (root.mode === "live") liveAdapter.focusEnd();
        else area.forceActiveFocus();
    }
    // The page drawn, holding the keyboard with no block open (A4-4).
    function focusDocument() {
        if (root.pageId.length === 0) return;
        if (root.mode === "live") liveAdapter.focusDocument();
        else area.forceActiveFocus();
    }
    readonly property alias liveEditor: liveAdapter
    // No head row (title, word count, mode chips): the page sits in the
    // Knowledge document, which has no toolbar (DG-071).
    property bool bare: false

    property bool _loading: false
    property bool _dirty: false
    // Track original raw body & line endings so edits preserve CRLF and NBSP
    // elsewhere in the document (KNOW-5).
    property bool _hadCrlf: false
    property string _rawLoaded: ""
    property string _shownLoaded: ""
    // The page the text field actually holds. Writes go here, never to
    // `pageId`: by the time pageId has changed it names the page being opened,
    // and writing the old text there is how "+" used to overwrite a new page
    // with the previous one's unsaved draft — and lose it from the old page.
    property string _loadedId: ""

    function load() {
        const body = root.pageId.length > 0 ? AppController.docPageBody(root.pageId) : "";
        const normalized = body.replace(/\r\n/g, "\n");
        const samePage = root._loadedId === root.pageId && root.pageId.length > 0;
        // Avoid resetting the TextArea (which clears the Qt undo stack!) when
        // reloading the same page with unchanged text.
        if (samePage && root._rawLoaded === body) {
            root._dirty = false;
            return;
        }
        root._loading = true;
        root._loadedId = root.pageId;
        root._hadCrlf = body.indexOf("\r\n") >= 0;
        root._rawLoaded = body;
        area.text = normalized;
        root._shownLoaded = area.text;
        root._loading = false;
        root._dirty = false;
    }

    // What is saved: apply minimal prefix/suffix edit onto `_rawLoaded` (with
    // normalised line ends) so CRLF and NBSP outside the edited span survive
    // verbatim (KNOW-5).
    function _body() {
        const now = area.text;
        if (now === root._shownLoaded) return root._rawLoaded;
        const old = root._shownLoaded;
        let p = 0;
        const lim = Math.min(old.length, now.length);
        while (p < lim && old.charCodeAt(p) === now.charCodeAt(p)) p++;
        let s = 0;
        while (s < old.length - p && s < now.length - p
               && old.charCodeAt(old.length - 1 - s) === now.charCodeAt(now.length - 1 - s)) s++;
        const rawNorm = root._rawLoaded.replace(/\r\n/g, "\n");
        const patched = rawNorm.length === old.length
            ? rawNorm.substring(0, p) + now.substring(p, now.length - s) + rawNorm.substring(rawNorm.length - s)
            : now;
        return root._hadCrlf ? patched.replace(/\n/g, "\r\n") : patched;
    }

    // Write now rather than in 250 ms. Called before anything that changes
    // which document is open, and on destruction.
    function flush() {
        saveTimer.stop();
        if (!root._dirty || root._loadedId.length === 0) return;
        AppController.setDocPageBody(root._loadedId, root._body());
        root._dirty = false;
    }

    // Every way the open page changes — a click, "+", a new subpage, a delete —
    // goes through here, so the flush does not depend on each caller
    // remembering to do it first.
    onPageIdChanged: {
        root.flush();
        // Remote images were allowed for the page they were allowed on only.
        previewDoc.allowRemoteImages = false;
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
            if (root._dirty || root.pageId.length === 0) return;
            const fresh = AppController.docPageBody(root.pageId);
            if (fresh !== root._body()) root.load();
        }
        function onRowsInserted() { root._titleRev++ }
        function onRowsRemoved() { root._titleRev++ }
        function onModelReset() { root._titleRev++; root.load() }
    }

    Timer {
        id: saveTimer
        interval: 250
        onTriggered: {
            if (root._loadedId.length === 0) return;
            AppController.setDocPageBody(root._loadedId, root._body());
            root._dirty = false;
        }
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
            Layout.preferredHeight: 38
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
                        const _r = root._titleRev;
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
                    text: I18n.t("docs.words").arg(area.text.trim().length === 0
                                                   ? 0
                                                   : area.text.trim().split(/\s+/).length)
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
                Repeater {
                    model: ["live", "split", "edit"]
                    delegate: Rectangle {
                        id: modeChip
                        required property var modelData
                        objectName: "docpage-mode-" + modelData
                        implicitWidth: 48; implicitHeight: 22
                        radius: Theme.radiusSm
                        color: root.mode === modelData ? Theme.withAlpha(Theme.accent, 0.18)
                             : modeMA.hovered ? Theme.panel3 : "transparent"
                        border.color: root.mode === modelData ? Theme.accent : Theme.border
                        border.width: 1
                        Text {
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: I18n.t("docs.mode." + modelData)
                            color: root.mode === modelData ? Theme.text : Theme.textDim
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

            // Unified Markdown editor: in "live" mode MdLivePreview renders
            // rich formatting, tables, callouts & images in place; in "split"
            // and "edit" modes it shows syntax-highlighted source.
            Flickable {
                id: editorScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                clip: true
                contentWidth: width
                contentHeight: Math.max(height, area.implicitHeight)
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: ThinScrollBar { cue: true }

                Item {
                    width: editorScroll.width
                    height: Math.max(editorScroll.height, area.implicitHeight)
                    QQC.TextArea {
                        id: area
                        width: parent.width
                        height: parent.height
                        QQC.ContextMenu.menu: TextEditMenu {
                            editor: area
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
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        color: Theme.text
                        font.family: root.mode === "live" ? Theme.fontUi : Theme.fontMono
                        font.pixelSize: root.mode === "live" ? Theme.fsLg : Theme.fsMd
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
                            if (mdEditor.claimsShortcut(event.key, event.modifiers)) event.accepted = true;
                        }
                        Keys.onPressed: (event) => {
                            if (DesktopKeys.atEdge(area, event)) return;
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
                            const f6 = event.key === Qt.Key_F6 && (mods & ~Qt.ShiftModifier) === Qt.NoModifier;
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
                    MdLivePreview {
                        id: livePreview
                        editor: area
                        flickable: editorScroll
                        rich: root.mode === "live"
                        leading: 1.7
                        onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
                    }
                }
            }

            // Compatibility shim on top of the unified MdLivePreview editor so
            // existing callers (NotesView focus/jump helpers) work without
            // keeping a separate MdBlockEditor instance for Docs.
            Item {
                id: liveAdapter
                objectName: "docpage-live"
                visible: false
                readonly property QQC.TextArea editor: area
                readonly property bool documentFocused: area.activeFocus
                readonly property bool editing: area.activeFocus
                readonly property string rawText: root._body()
                function flush() { root.flush(); }
                function insertRefs(refs) { area.insert(area.cursorPosition, refs); }
                function focusEnd() {
                    area.forceActiveFocus();
                    area.cursorPosition = area.length;
                }
                function focusDocument() { area.forceActiveFocus(); }
                function editLine(line, atStart) {
                    const lines = area.text.split("\n");
                    let off = 0;
                    const idx = Math.max(0, Math.min(line, lines.length - 1));
                    for (let i = 0; i < idx; i++) off += lines[i].length + 1;
                    if (!atStart) off += lines[idx].length;
                    area.forceActiveFocus();
                    area.cursorPosition = off;
                }
                function jumpToHeading(heading) {
                    const target = String(heading || "").trim().toLowerCase();
                    if (!target) return;
                    const lines = area.text.split("\n");
                    let off = 0;
                    for (let i = 0; i < lines.length; i++) {
                        const m = lines[i].match(/^#{1,6}\s+(.*)$/);
                        if (m && m[1].trim().toLowerCase() === target) {
                            area.forceActiveFocus();
                            area.cursorPosition = off;
                            return;
                        }
                        off += lines[i].length + 1;
                    }
                }
            }

            Rectangle {
                visible: root.mode === "split"
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: Theme.border
            }

            MdView {
                id: preview
                objectName: "docpage-preview"
                visible: root.mode === "split"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                document: previewDoc
                scrollCue: true
                // Checkboxes write through the editor, so a tick is one undo
                // step there; links follow the same rules as in notes.
                editorDocument: area.textDocument
                onSourceRequested: (line) => {
                    area.forceActiveFocus();
                    area.cursorPosition = previewDoc.positionForLine(line);
                }
                onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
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
        // The preview follows the text field rather than the stored body, so it
        // keeps up while typing instead of lagging by the debounce.
        text: area.text
        allowRemoteImages: false
        // Relative image paths resolve here; absolute local paths work anywhere.
        imageBaseDir: AppController.dataDir + "/attachments"
        palette: Theme.mdPalette
        ticketTitles: AppController.taskTitles
    }
}
