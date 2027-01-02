pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "ImageGallery.js" as ImageGallery

// Rich mode for one markdown text area (APP-313): the highlighter over its
// source and the two layers drawn around it, so the note, the task
// document, the task dialog and the tracker's text all draw the same way.
// Off `rich`, the highlighter only colours the source (Notes' split and edit).
//
// Put it beside the editor: the layers go into the editor's parent, the code
// box under the text and the rest over it.
//
// Ctrl+click opens what is under the pointer, as a click does in a drawn
// note: an address through LinkConfirmDialog, a file attached here, a
// footnote's text below; a note, a task, a tag or a person is handed to the
// host as internalLinkActivated.
Item {
    id: root
    objectName: "md-live-preview"

    required property QQC.TextArea editor
    required property MarkdownEditorController controller
    // The owner and document (or load generation), independent of typing.
    required property string documentKey
    // Optional enclosing Flickable: when given, decorations are windowed to
    // the visible viewport (+ overscan) rather than built for the whole note.
    property Flickable flickable: null
    // A task can contain several editors inside the same scrolling document.
    property Item viewport: flickable
    property bool rich: true
    // Read-only text (the tracker's): all of it drawn, boxes not clickable.
    property bool readOnly: false
    // H1 against the text: twice it, as the sheet's 30 over 15 (a-07).
    property real headingScale: 2
    // Line height as a multiple of the text, in rich only; 0 keeps the
    // font's own. Notes 1.7, the task document 1.65 (a-02, R3-083/R3-038).
    property real leading: 0
    // Notes' columns (dogfood 2026-10-19): how far short of the editor's
    // right edge prose stops, and code blocks and tables. 0: at the edge.
    // Every mode, not only rich - the highlighter sets them as block margins.
    property real proseRight: 0
    property real wideRight: 0

    signal internalLinkActivated(string kind, string target)
    // The ticket a read text belongs to: its pictures open with all the
    // ticket's others a ← / → away (dogfood 2026-10-21). Empty for a note.
    property string imageTaskId: ""
    // A tracker's text, read only («C · тише»): code in muted colours,
    // names in the text's colour with an underline.
    property bool quiet: false
    // The ticket's pictures as its texts show them (ImageGallery.ordered).
    property var imageOrder: []
    // Find in the note (NoteFindBar): its matches, query, case and current
    // one, for a table's grid to tint in its cells.
    property var findMatches: []
    property string findQuery: ""
    property bool findCaseSensitive: false
    property int findCurrent: -1

    readonly property alias highlighter: hl
    // The control performs the native edit. Its syntax highlighter only
    // steps over line spacing or indent changes made between user edits.
    function pasteLines(text: string, selectInserted: bool): bool {
        if (!text || root.readOnly || root.editor.readOnly || root.editor.inputMethodComposing) return false;
        // Keep the native single-line undo boundary. In a multiline paste,
        // insert plain text with the paragraph's existing leading and margins.
        // A clipboard fragment otherwise lays out all lines at the wrong height first.
        if (!selectInserted && !text.includes("\n") && !text.includes("\r")) return false;
        const start = root.editor.selectionStart;
        root.controller.replaceRange(start, root.editor.selectionEnd, text);
        if (selectInserted) root.editor.select(start, root.editor.cursorPosition);
        return true;
    }
    function pastePlainLines(): bool {
        return root.pasteLines(AppController.clipboardPlainText(), false);
    }
    function textHistory(redo: bool): bool {
        if (root.readOnly || root.editor.readOnly || root.editor.inputMethodComposing) return false;
        if (redo) {
            if (!root.editor.canRedo) return false;
            root.editor.redo();
            hl.passLayoutHistory(true);
        } else {
            if (!root.editor.canUndo) return false;
            hl.passLayoutHistory(false);
            root.editor.undo();
        }
        return true;
    }
    function historyKey(event): bool {
        const redo = event.matches(StandardKey.Redo);
        if (!redo && !event.matches(StandardKey.Undo)) return false;
        if (!root.textHistory(redo)) return false;
        event.accepted = true;
        return true;
    }
    // A task reference reads as its key in a pill (a-05), so the key is
    // what is drawn over "#APP-1" and what its hidden source is as wide as.
    readonly property var _ticketLabels: AppController.taskKeys
    // Keep the height constant across bands. Moving both edges separately
    // would rebuild the overlays twice for a single scroll step.
    readonly property int _band: 384
    readonly property int _overscan: 128
    readonly property bool _windowed: root.viewport !== null && root.viewport.height > 0
    readonly property real _rawTop: {
        if (!root._windowed) return 0;
        // Track the whole path, including the content item's negative y.
        // Expanding a checklist above the editor also changes the visible lines.
        let top = 0;
        for (let item = root.editor; item && item !== root.viewport; item = item.parent)
            top += item.y;
        return Math.max(0, -top);
    }
    readonly property real _winTop: Math.max(0, Math.floor((root._rawTop - root._overscan) / root._band) * root._band)
    readonly property real _winHeight: root._windowed ? root.viewport.height + root._band + 2 * root._overscan : 0
    // contentsChange fires before Qt has laid out a paste. Hit-testing from
    // that signal forces a layout of the unfinished document. Coalesce the
    // text, layout and scrollbar changes before querying the final viewport.
    property var decorations: []
    function _refreshDecorations() {
        // A zero height asks the highlighter for the entire document. Only
        // editors without a viewport need that, never a pane awaiting layout.
        root.decorations = root.rich && (!root.viewport || root._windowed)
                         ? hl.viewportDecorations(root._winTop, root._winHeight, root.findMatches) : [];
    }
    onViewportChanged: Qt.callLater(root._refreshDecorations)
    on_WinTopChanged: Qt.callLater(root._refreshDecorations)
    on_WinHeightChanged: Qt.callLater(root._refreshDecorations)
    onFindMatchesChanged: Qt.callLater(root._refreshDecorations)
    onRichChanged: Qt.callLater(root._refreshDecorations)
    // The sizes both the highlighter (what it hides) and the overlay (what
    // it draws there) go by, from the sheet's 15px text (H2/Q-Knowledge).
    readonly property int _body: root.editor.font.pixelSize
    readonly property var metrics: ({
        body: root._body,
        leading: root.rich ? root.leading : 0,
        // `code`: 5 either side (a-06).
        codePad: Math.round(root._body / 3),
        // A task: ring 9, gap 5, key 13 in bold, padded 7 in a fill;
        // quiet the ring and the key at the text's size, underlined.
        ring: Math.round(root._body * 0.6),
        ringGap: Math.round(root._body / 3),
        ticketPad: Style.chipFill ? Math.round(root._body * 7 / 15) : 0,
        ticketScale: Style.chipFill ? 13 / 15 : 1,
        ticketChrome: Math.round(root._body * 0.6) + Math.round(root._body / 3)
                      + 2 * (Style.chipFill ? Math.round(root._body * 7 / 15) : 0),
        // A picture: 200 high, its caption 6 under it (a-09).
        figure: Theme.px(200),
        figureGap: Theme.px(6),
        figureSpace: Theme.px(200) + Theme.px(6),
        // Each loaded picture's box: its own aspect (dogfood 2026-10-30).
        figures: root._figures,
        proseRight: root.proseRight,
        wideRight: root.wideRight,
        // A table's cells (dogfood 2026-10-30, the sheet's 7 / 10): the
        // room around their text, the least a column wraps down to, the
        // header's weight.
        tablePadX: Theme.spMd,
        tablePadY: Theme.spSm,
        tableMinColumn: Theme.px(120),
        tableHeadWeight: Theme.fwTitle
    })
    // A picture's box keeps its aspect, no wider than the text column and
    // never enlarged; a very tall one stops at figureMax. The size is the
    // file's, as the drawn Image reports it; until then the stand-in box.
    readonly property int figureMax: Theme.px(640)
    // Measurements above the viewport set the margins below them. Never
    // evict those while scrolling. Beyond the budget, the remaining images
    // keep their standard boxes and Image.PreserveAspectFit.
    readonly property int _figureLimit: 1024
    readonly property int _figureBudget: 256 * 1024
    property int _figureCount: 0
    property int _figureBytes: 0
    property var _figureNatural: ({})
    property var _figureUpdates: null
    onDocumentKeyChanged: {
        // Even with the same URL, a different document needs its own Ready
        // notification. Drop the old delegates, including pending loads.
        for (const d of root.decorations || []) {
            if (!d || d.kind !== "image") continue;
            root.decorations = [];
            Qt.callLater(root._refreshDecorations);
            break;
        }
        if (root._figureCount) {
            root._figureCount = 0;
            root._figureBytes = 0;
            root._figureUpdates = null;
            root._figureNatural = ({});
        }
    }
    function _figureSeen(src: string, w: real, h: real) {
        if (!src || !(w > 0 && h > 0) || !isFinite(w) || !isFinite(h)) return;
        const had = (root._figureUpdates || root._figureNatural)[src];
        if (had && had.w === w && had.h === h) return;
        if (!had) {
            const cost = 128 + 2 * src.length; // key and estimated record cost
            if (root._figureCount >= root._figureLimit || root._figureBytes + cost > root._figureBudget) return;
            root._figureCount++;
            root._figureBytes += cost;
        }
        // Several images often finish together. Publish one metrics change
        // for the batch, since each one triggers a full rehighlight.
        if (!root._figureUpdates) {
            root._figureUpdates = Object.assign({}, root._figureNatural);
            Qt.callLater(root._publishFigures);
        }
        root._figureUpdates[src] = { w: w, h: h };
    }
    function _publishFigures() {
        if (!root._figureUpdates) return;
        const batch = root._figureUpdates;
        root._figureUpdates = null;
        root._figureNatural = batch;
    }
    readonly property var _figures: {
        const column = Math.max(0, root.editor.width - root.proseRight);
        const out = {};
        for (const src in root._figureNatural) {
            const n = root._figureNatural[src];
            if (!(n.w > 0 && n.h > 0) || column <= 0) continue;
            const scale = Math.min(1, column / n.w, root.figureMax / n.h);
            out[src] = { w: Math.max(1, Math.floor(n.w * scale)), h: Math.max(1, Math.round(n.h * scale)) };
        }
        return out;
    }
    // The caret / selection range the source shows at; -1 when nothing is.
    readonly property int revealStart: hl.revealStart
    readonly property int revealEnd: hl.revealEnd

    width: 0
    height: 0

    MdLiveDecorations {
        parent: root.editor.parent
        editor: root.editor
        under: true
        z: root.editor.z - 1
        visible: root.rich && root.editor.visible
        decorations: root.decorations
        metrics: root.metrics
        revealStart: hl.revealStart
        revealEnd: hl.revealEnd
        highlighter: hl
    }
    // Ctrl+click on a link, between the text and what is drawn over it. Any
    // other press goes on to the text.
    MouseArea {
        id: linkArea
        objectName: "md-live-link-area"
        parent: root.editor.parent
        x: root.editor.x
        y: root.editor.y
        z: root.editor.z + 0.5
        width: root.editor.width
        height: root.editor.height
        visible: root.editor.visible
        cursorShape: Qt.IBeamCursor
        onPressed: (mouse) => {
            if (!(mouse.modifiers & Qt.ControlModifier)) {
                mouse.accepted = false;
                return;
            }
            const link = root.linkAt(mouse.x, mouse.y);
            if (link.length === 0) {
                mouse.accepted = false;
                return;
            }
            root.open(link);
        }
        // A tracker's text shows an address without its "https://"; the
        // whole of it under the pointer (dogfood 2026-10-30 #10).
        property string hoverLink: ""
        hoverEnabled: root.quiet
        onPositionChanged: (mouse) => {
            const link = root.quiet ? root.linkAt(mouse.x, mouse.y) : "";
            linkArea.hoverLink = /^https?:/i.test(link) ? link : "";
        }
        onExited: linkArea.hoverLink = ""
        QQC.ToolTip.visible: linkArea.hoverLink.length > 0
        QQC.ToolTip.delay: 500
        QQC.ToolTip.text: linkArea.hoverLink
    }
    MdLiveDecorations {
        objectName: "md-live-decorations"
        linkUnderline: root.quiet ? Theme.linkTone : Theme.linkUnderline
        parent: root.editor.parent
        editor: root.editor
        z: root.editor.z + 1
        onImageActivated: (src) => root.openImage(src)
        onImageSized: (src, w, h) => root._figureSeen(src, w, h)
        visible: root.rich && root.editor.visible
        tasksClickable: !root.readOnly
        controller: root.controller
        decorations: root.decorations
        metrics: root.metrics
        revealStart: hl.revealStart
        revealEnd: hl.revealEnd
        highlighter: hl
        tableEditor: root.rich && !root.readOnly ? tables : null
        findMatches: root.findMatches
        findQuery: root.findQuery
        findCaseSensitive: root.findCaseSensitive
        findCurrent: root.findCurrent
    }
    // A table is edited in its grid (dogfood 2026-10-30): the keys that
    // would walk or type through a row's pipes go a cell at a time.
    MdTableEditor {
        id: tables
        editor: root.editor
        enabled: root.rich && !root.readOnly
    }
    // A table's rows wrap to the editor's width: measured again with it.
    // Reveal range updates atomically so clicking across a long note never
    // sweeps an intermediate [oldStart .. newEnd] span over the whole document.
    function _syncReveal() {
        if (root.editor.activeFocus && !root.readOnly)
            hl.setRevealRange(root.editor.selectionStart, root.editor.selectionEnd);
        else
            hl.setRevealRange(-1, -1);
    }
    onReadOnlyChanged: root._syncReveal()
    Connections {
        target: root.editor
        function onWidthChanged() { hl.tablesResized(); }
        function onCursorPositionChanged() { root._syncReveal(); }
        function onSelectionStartChanged() { root._syncReveal(); }
        function onSelectionEndChanged() { root._syncReveal(); }
        function onActiveFocusChanged() { root._syncReveal(); }
    }

    // The link under a point of the editor, "" for none.
    function linkAt(x: real, y: real): string {
        return root.linkAtPosition(root.editor.positionAt(x, y));
    }
    function linkAtPosition(pos) { return hl.linkAtPosition(pos); }
    function openMarkdownTarget(link: string) { root.open(link); }

    // As MdView opens a link it draws.
    function open(link: string) {
        if (link.startsWith("heap://")) {
            const rest = link.substring(7);
            const slash = rest.indexOf("/");
            if (slash <= 0) return;
            const kind = rest.substring(0, slash);
            let target = rest.substring(slash + 1);
            try { target = decodeURIComponent(target); } catch (e) { /* keep it as written */ }
            if (kind === "fn") {
                root._toFootnote(target);
                return;
            }
            root.internalLinkActivated(kind, target);
            return;
        }
        if (/^attachments\/[0-9a-f]{32}\.(png|jpe?g|gif|webp|bmp)$/.test(link) && root.openImage(link)) return;
        if (attOpener.openLink(link, () => root.editor.text)) return;
        linkConfirm.openLink(link);
    }

    // A picture of the text, whole in the viewer, with the text's (or the
    // ticket's) other pictures. False when `src` is not one it can open.
    function openImage(src: string): bool {
        if (!ImageGallery.openable(src)) return false;
        const doc = [];
        for (const d of hl.documentImages())
            doc.push({ src: String(d.src || ""), alt: String(d.alt || "") });
        const ticket = root.imageTaskId.length > 0 ? AppController.trackerImages(root.imageTaskId) : [];
        const g = ImageGallery.build(src, root.imageTaskId, ticket, doc, root.imageOrder);
        if (g.items.length === 0) return false;
        if (!root._imageViewer) root._imageViewer = imageViewerComponent.createObject(root);
        root._imageViewer.showImages(g.items, g.index);
        return true;
    }
    // The picture whose line the caret is on, opened; false for none (the
    // key is then the text's own).
    function openImageAtCaret(): bool {
        const hit = hl.imageAtPosition(root.editor.cursorPosition);
        return hit.src !== undefined ? root.openImage(String(hit.src || "")) : false;
    }
    property var _imageViewer: null
    Component {
        id: imageViewerComponent
        FileViewerDialog {}
    }

    // The caret to the footnote's own line ("[^id]: …").
    function _toFootnote(id: string) {
        const at = hl.footnoteOffset(id);
        if (at < 0) return;
        root.editor.forceActiveFocus();
        root.editor.cursorPosition = at;
    }

    LinkConfirmHost { id: linkConfirm }
    // Holds the "open this file?" dialog for attachment links.
    AttachmentChips { id: attOpener; visible: false; model: []; removable: false }

    // Markup hidden away from the caret in rich; the line (or the lines of
    // the selection) being edited shows its source. Nothing is revealed while
    // the editor does not hold the keyboard, nor ever in read-only text.
    MdHighlighter {
        id: hl
        onDocumentRevisionChanged: if (root.rich) Qt.callLater(root._refreshDecorations)
        headingScale: root.headingScale
        livePreview: root.rich
        monoFamily: Theme.fontMono
        // Headings in the headings' face, as the drawn note has them.
        displayFamily: root.rich ? Theme.fontDisplay : ""
        ticketTitles: root.rich ? root._ticketLabels : ({})
        metrics: root.metrics
        palette: Theme.editorPalette(root.quiet, root.rich)
    }
    // Wired here, not bound: a binding can fire before the text area's
    // document is ready.
    Component.onCompleted: {
        hl.target = root.editor.textDocument;
        root._syncReveal();
    }
}
