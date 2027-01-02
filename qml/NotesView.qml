// Notes view — single per-profile markdown canvas with @mention / #ticket
// autocomplete. Mirrors the DocsView layout (header bar + scrollable body)
// and the docsState round-trip pattern.
pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "KeyRules.js" as KeyRules
import "MarkdownSource.js" as Source
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import TodoCpp
import "Mention.js" as Mention
import "NotesWidth.js" as NotesWidth

Item {
    id: root

    // ── Mode: "rich" | "split" | "edit" | "live" ────────────────────
    // "rich" (the default, as Obsidian's live preview): one editor holding
    // the whole note, its markup hidden on every line the caret is not on, so
    // it reads as drawn and is still one text to select, copy and edit across
    // lines. "split": the source beside the drawn note (0.9.2). "edit": the
    // source alone. Ctrl+Shift+M steps rich -> split -> edit. "live", the
    // in-place block editor (APP-269), is only opened on request (tests).
    // Stored as settings.notes.view; the old settings.notes.mode is read only
    // for "source".
    property string viewMode: "rich"

    // The note's text without its title: past a "# " heading on the first
    // line and the blank lines under it. {start: 0, end} when there is none.
    function _bodyRange(): var {
        const total = editor.length;
        const head = editor.getText(0, Math.min(total, 1024));
        const first = head.indexOf("\n");
        if (first < 0 || !/^#\s+\S/.test(head.substring(0, first))) return { start: 0, end: total };
        let at = first + 1;
        while (at < head.length && head.charAt(at) === "\n") at++;
        return { start: at, end: total };
    }

    function _readViewMode() {
        const raw = AppController.appSettingsJson || "";
        if (!raw.length) return "rich";
        try {
            const s = JSON.parse(raw);
            const n = (s && s.notes) || {};
            if (n.view === "rich" || n.view === "edit" || n.view === "split" || n.view === "live") return n.view;
            if (n.mode === "source") return "edit";
        } catch (e) {}
        return "rich";
    }
    function _writeViewMode(mode) {
        const raw = AppController.appSettingsJson || "";
        let s = {};
        if (raw.length) {
            try { s = JSON.parse(raw); } catch (e) { s = {}; }
        }
        s.notes = Object.assign({}, s.notes || {}, { view: mode });
        AppController.appSettingsJson = JSON.stringify(s);
    }
    // Each optional renderer is constructed synchronously on first use, so
    // a key pressed immediately after the switch reaches the selected mode.
    readonly property MdBlockEditor _blocks: liveHost.item as MdBlockEditor
    readonly property MdView _preview: previewHost.item as MdView
    function _prepareMode() {
        if (root.viewMode === "live") {
            const source = root._loadedOnce ? root._noteSnapshot() : "";
            if (root._loadedOnce) root._wiki = AppController.wikiTargets(source);
            liveHost.active = true;
            if (root._loadedOnce) root._blocks.text = source;
        } else {
            if (root._blocks) root._blocks.flush();
            if (root.viewMode === "split") previewHost.active = true;
        }
    }
    function _openExternal(url) {
        // Reuse the reader's URL handling, including its confirmation prompt.
        previewHost.active = true;
        root._preview.openExternal(url);
    }
    onViewModeChanged: {
        if (!_loadedOnce) return;
        root._prepareMode();
        root._writeViewMode(viewMode);
    }

    // Set by the command palette when a search hit lands in this note; the
    // caret goes to that line and the property is handed back for clearing.
    property var requestedHit: null
    signal jumpConsumed()

    // From Ctrl+K (DG-070): a doc page to open in the document, a catalogue
    // entry (reference, snippet, contact) to find in the list. Handed back
    // for clearing, like requestedHit.
    property string requestedPage: ""
    signal pageConsumed()
    onRequestedPageChanged: _consumePage()
    function _consumePage() {
        if (requestedPage.length === 0) return;
        notesList.setFilter("");
        root.openPage(requestedPage);
        Qt.callLater(root.pageConsumed);
    }
    // A filter left behind showed "No matches" beside an open note on the
    // way back (IDIOT-KNOW-7).
    onVisibleChanged: {
        if (visible) return;
        if (root._loadedOnce) root._flushPending();
        if (root._loadedOnce && root._noteShown && root._loadedProfileId === AppController.activeProfileId
                && root._loadedNoteId === AppController.activeNoteId) root._rememberCaret();
        if (requestedFilter.length === 0) notesList.setFilter("");
    }
    property string requestedFilter: ""
    property string requestedDocKind: ""
    signal filterConsumed()
    onRequestedFilterChanged: _consumeFilter()
    function _consumeFilter() {
        if (requestedFilter.length === 0) return;
        if (root.mode === "docs") {
            if (root.requestedDocKind) root.selectDocTab(root.requestedDocKind);
            root._showDocList = true;
        } else if (!root._listShown) root._listPref = "shown";
        notesList.setFilter(requestedFilter);
        Qt.callLater(root.filterConsumed);
    }
    onRequestedHitChanged: if (requestedHit) Qt.callLater(root._consumeJump)
    function _lineJumpPending() {
        const hit = root.requestedHit;
        return !!hit && hit.kind === "note" && hit.line >= 0
            && hit.profileId === AppController.activeProfileId && hit.id === AppController.activeNoteId;
    }
    function _consumeJump() {
        const hit = root.requestedHit;
        if (!hit || !root._loadedOnce) return;
        // A later click can select another note before the next layout pass.
        // Never apply a stale caret request to that editor.
        if (hit.profileId === AppController.activeProfileId) {
            if (root.docs && ["doc", "contact", "snippet"].includes(hit.kind)) {
                // Browsing another tab leaves the page form parked.
                root._showCatalogHit(hit);
            } else if (hit.kind === "docPage" && root.docs && hit.id === root.pageId) {
                if (hit.line >= 0) root._documents.page.revealLine(hit.line, hit);
                else root._documents.page.focusDocument();
            } else if (hit.kind === "note" && !root.docs && hit.id === AppController.activeNoteId) {
                // A hit can point back to the note behind the task list.
                // In that case the active note id never changes.
                notesList.leaveTaskNotes(false);
                notesList.setFilter("");
                root.pageId = "";
                if (root._loadedNoteId !== hit.id || root._loadedProfileId !== hit.profileId)
                    root._loadFromController();
                if (hit.line >= 0) {
                    root._jumpToLine(Number(hit.line) + 1, hit);
                } else if (hit.resume) {
                    // Entering an already loaded view can have focused the
                    // editor before the explicit request reached this view.
                    root._restoreCaret();
                    root._focusEditor(true);
                }
                else root.takeFocus();
            }
        }
        if (root.requestedHit === hit) root.jumpConsumed();
    }

    // ── State for autocomplete popup ─────────────────────────────────
    property string acTrigger: ""        // "@" or "#" or ""
    property int    acTriggerPos: -1     // index of trigger char in editor.text
    property string acFilter: ""
    property var    acMatches: []
    property int    acSelected: 0
    // The field the list serves: the source editor, or the open block of
    // the drawn note — where nothing came up at all (KNOW-8).
    property var    _acField: editor
    // Keep only the current completion's snapshot. Re-filtering a prefix
    // should not fetch thousands of roles or reparse a log per character.
    property var _acNotes: null
    property var _acHeadings: null
    property var _acTasks: null

    // ── Links pane (HEAP-79) ─────────────────────────────────────────
    // Two lists: the notes that link here (what "backlinks" means — it used to
    // show this note's own links under that name, and flag a link to an
    // existing note as broken because no heading here carried its name), and
    // this note's own links, each resolved against every note.
    //
    // Both are computed after typing pauses, not on every keystroke: over a
    // 3 MB note the live binding cost seconds per character. Empty (and
    // uncomputed) while the pane is hidden.
    // Shown beside the note when there is room (sheet H2-Knowledge).
    property bool showBacklinks: root.width > Theme.px(root.viewMode === "split" ? 1260 : 1000)
    readonly property bool _roomForDetails: root.width >= Theme.px(1230) && !root._short
    property var  _incoming: []
    // APP-269: the tasks the note names, the tasks that link here, the
    // note's links out of Tabless.
    property var  _taskRefs: []
    property var  _taskLinks: []
    NoteWebLinks {
        id: webLinks
        objectName: "note-web-links"
        onBusyChanged: if (!busy) root._resolveTaskRefs()
    }
    function _resolveTaskRefs() {
        const keys = webLinks.taskKeys;
        // The worker extracts spelling only. Resolve titles, status and
        // ambiguous external IDs against the current profile on the UI thread.
        root._taskRefs = keys.length && root._noteShown
                && root._loadedProfileId === AppController.activeProfileId
                && root._loadedNoteId === AppController.activeNoteId ? AppController.noteTaskTargets(keys) : [];
    }
    readonly property var _external: webLinks.rows
    // Something to list beside the note (or under it, when narrow).
    readonly property bool _hasBacklinks: root._incoming.length > 0 || root._taskLinks.length > 0
    readonly property bool _hasLinks: root._hasBacklinks || root._taskRefs.length > 0 || webLinks.total > 0
    // The save runs before both reference timers. Reuse its plain-text
    // snapshot rather than serialising a large QTextDocument two more times.
    function _noteSnapshot() {
        return root._loadedOnce && !root._reloading && !persistTimer.running
                && root._loadedNoteId === AppController.activeNoteId
                && root._loadedProfileId === AppController.activeProfileId
                && root._loadedText.length === editor.length ? root._loadedText : editor.text;
    }
    property bool _incomingDirty: true
    function _refreshLinks(snapText) {
        // Beside the note when there is room, under its text when there is
        // not (A4-12): computed whenever a note is on screen.
        if (!root._noteShown) {
            root._incomingDirty = true;
            root._incoming = []; root._taskRefs = []; root._taskLinks = []; webLinks.clear();
            return;
        }
        const snap = snapText !== undefined ? snapText : root._noteSnapshot();
        // Backlinks depend on the other documents and the target's name.
        // A body-only edit here cannot change who links to this note.
        if (root._incomingDirty) {
            root._incoming = AppController.backlinksToNote(AppController.activeNoteId);
            root._taskLinks = AppController.tasksLinkingToNote(AppController.activeNoteId);
            root._incomingDirty = false;
        }
        webLinks.update(root._loadedProfileId, root._loadedNoteId, snap,
                        root.viewMode === "live" && root._blocks ? root._blocks.document : mdDocument);
        // The same body can be refreshed after a linked task changed.
        if (!webLinks.busy || !webLinks.taskKeys.length) root._resolveTaskRefs();
    }
    // How each [[target]] reads in the drawn note: a task chip, "no such".
    property var _wiki: ({})
    on_NoteShownChanged: if (root._loadedOnce && root._noteShown) linksTimer.restart()
    Timer {
        id: linksTimer
        interval: editor.length > 100000 ? 1000 : 400
        onTriggered: root._refreshLinks()
    }

    // Let typing settle before resolving links and attachment references.
    Timer {
        id: referencesTimer
        interval: editor.length > 100000 ? 900 : 300
        onTriggered: {
            const snap = root._noteSnapshot();
            if (root.viewMode === "live") root._wiki = AppController.wikiTargets(snap);
            root._refreshAttachments(snap);
        }
    }

    // ── Attachments ──────────────────────────────────────────────────
    // A note's files are the ones its text links ("attachments/<id>"), so the
    // chips are read from the text and removing one takes the link out.
    property var _noteAttachments: []
    function _refreshAttachments(snapText) {
        const snap = snapText !== undefined ? snapText : editor.text;
        root._noteAttachments = snap.indexOf("attachments/") >= 0
            ? AppController.markdownAttachments(snap) : [];
    }
    // Puts markdown links to stored files at the caret, each in a paragraph of
    // its own so an image renders as an image. One edit: one Ctrl+Z.
    // A directory, link or snippet shown in Docs has no note editor. A page
    // being composed owns its attachments until that page is committed.
    readonly property bool _canAttach: root._noteShown || !!root._documents
        && ((!!root._documents.draft && root._documents.draft.visible) || (!!root._documents.page && root._documents.page.visible))
    function insertAttachmentRefs(added) {
        if (!root._canAttach || !added || added.length === 0) return 0;
        const refs = added.map(a => a.ref).join("\n\n");
        // Into the document on screen, not the hidden source field, whose
        // caret sat at 0: files landed above the title (KNOW-7).
        if (!root._creatingPage && root.pageId.length > 0) {
            root._documents.page.insertRefs(refs);
            return added.length;
        }
        if (!root._creatingPage && root.viewMode === "live") {
            root._blocks.insertRefs(refs);
            root._blocks.flush();
            root._refreshAttachments();
            return added.length;
        }
        // Over the selection, as one edit: one Ctrl+Z takes the picture
        // back out (it was a remove and an insert, two).
        const field = root._creatingPage ? root._documents.draft.contentEditor : editor;
        const from = field.selectionStart;
        const to = field.selectionEnd;
        const total = field.length;
        let before = "";
        if (from > 0 && field.getText(from - 1, from) !== "\n") before = "\n\n";
        else if (from > 1 && field.getText(from - 2, from - 1) !== "\n") before = "\n";
        const after = (to < total && field.getText(to, to + 1) !== "\n") ? "\n\n" : "\n";
        if (root._creatingPage) {
            const block = before + refs + after;
            if (!mdDocument.replaceRange(field.textDocument, from, to, block)) return 0;
            field.cursorPosition = from + block.length;
            field.forceActiveFocus();
            return added.length;
        }
        mdEditor.replaceRange(from, to, before + refs + after);
        root._refreshAttachments();
        return added.length;
    }
    AttachmentImport { id: attachmentImport }
    function attachUrls(urls) {
        if (!root._canAttach || !urls || urls.length === 0) return 0;
        const list = [];
        for (let i = 0; i < urls.length; ++i) list.push(urls[i]);
        const page = root.pageId;
        const note = AppController.activeNoteId;
        const mode = root.viewMode;
        const drafting = root._creatingPage;
        const draftId = drafting ? root._documents.draft.pageId : "";
        const field = drafting ? root._documents.draft.contentEditor : editor;
        if (page && !drafting) root._documents.page.flush();
        const body = page && !drafting ? AppController.docPageBody(page) : field.text;
        const start = field.selectionStart, end = field.selectionEnd;
        return attachmentImport.read(list, true, false, files => {
            if (!root.visible || !root._canAttach || root.pageId !== page || mode !== root.viewMode || drafting !== root._creatingPage)
                return false;
            if (drafting) {
                if (draftId !== root._documents.draft.pageId || body !== field.text) return false;
                field.select(start, end);
            } else if (page) {
                if (body !== AppController.docPageBody(page)) return false;
            } else {
                if (note !== AppController.activeNoteId || body !== editor.text) return false;
                if (mode !== "live") editor.select(start, end);
            }
            return root.insertAttachmentRefs(files) > 0;
        });
    }
    // Ctrl+V with a file or a picture on the clipboard. A picture wins over
    // the text a browser or a messenger puts beside it (dogfood 2026-10-30);
    // the toast says Ctrl+Shift+V is the text instead.
    // The note's text right after such a paste, and what the picture went
    // over: while the text is still that, Ctrl+Shift+V swaps it for the text.
    property string _pastedPictureText: ""
    property var _pastedPictureOver: ({ from: 0, to: 0 })
    function pasteAttachment() {
        if (!root._canAttach || !AppController.clipboardHasAttachment()) return false;
        const urls = AppController.clipboardAttachmentUrls();
        if (urls.length > 0 && AppController.deferAttachmentImport(urls)) {
            root.attachUrls(urls);
            return true;
        }
        const withText = AppController.clipboardPlainText().trim().length > 0;
        const over = { from: editor.selectionStart, to: editor.selectionEnd };
        const added = root.insertAttachmentRefs(AppController.importClipboardAttachments());
        root._pastedPictureText = added > 0 && withText && root._noteShown && root.viewMode !== "live" ? editor.text : "";
        root._pastedPictureOver = over;
        if (root._pastedPictureText.length > 0)
            AppController.showToast(I18n.t("notes.paste.image").arg(AppController.keyText("Ctrl+Shift+V")));
        return true;
    }
    // Ctrl+Shift+V: the clipboard's text, in place of a picture just pasted.
    function pasteAsText() {
        if (root._pastedPictureText.length > 0 && root._pastedPictureText === editor.text) {
            livePreview.textHistory(false);
            editor.select(root._pastedPictureOver.from, root._pastedPictureOver.to);
        }
        root._pastedPictureText = "";
        editor.paste();
    }
    // Ctrl+V with a table on the clipboard - a page's <table>, a
    // spreadsheet's rows, a spec page's glued cells - pastes it as a pipe
    // table, a block of its own (dogfood 2026-10-19). The clipboard's own
    // text goes in first and the table replaces it as a second undo step:
    // one Ctrl+Z after a table you did not want leaves the plain paste
    // (review 2026-10-19). Ctrl+Shift+V is "paste as plain text" outright.
    function pasteBlock() {
        if (!root._noteShown || root.viewMode === "live" || editor.readOnly || editor.inputMethodComposing) return false;
        const paste = AppController.clipboardNotePaste();
        if (!paste.text && !paste.table) return false;
        if (Diagnostics.recording) AppController.perfMarkShown("paste", editor);
        const start = editor.selectionStart, end = editor.selectionEnd;
        mdEditor.setSelection(start, end);
        if (mdEditor.pasteLog(paste.text, livePreview.wideRight)) return true;
        const table = !!paste.table && !mdEditor.insideFence();
        // Qt's native paste keeps a single-line insertion separate from
        // the next typed word in Undo. A bare insertText can merge them.
        if (!table && !paste.text.includes("\n") && !paste.text.includes("\r")) return false;
        if (paste.text) {
            // Replace the selection literally, including a URL. Use the actual
            // inserted length because Qt folds a CRLF into one document position.
            const tail = editor.length - end;
            mdEditor.replaceRange(start, end, paste.text);
            if (table) editor.select(start, editor.length - tail);
            else editor.cursorPosition = editor.length - tail;
        }
        if (table) root.insertTableMarkdown(paste.table);
        return table || !!paste.text;
    }
    function insertTableMarkdown(md: string) {
        const s = editor.selectionStart, e = editor.selectionEnd;
        const len = editor.length;
        // A blank line above and below unless the text already has one: a
        // table right under a line of text reads as that paragraph's pipes.
        const lead = s === 0 ? "" : editor.getText(s - 1, s) !== "\n" ? "\n\n" : s > 1 && editor.getText(s - 2, s - 1) !== "\n" ? "\n" : "";
        const tail = e >= len ? "\n" : editor.getText(e, e + 1) !== "\n" ? "\n\n" : e + 1 < len && editor.getText(e + 1, e + 2) !== "\n" ? "\n" : "";
        mdEditor.setSelection(s, e);
        mdEditor.paste(lead + md + tail);
        editor.cursorPosition = s + lead.length + md.length;
    }
    // A table's rows and columns at the caret (TableOps): from the context
    // menu, the "/" menu, the palette and the notes.table.* keys.
    function tableOp(op: string): bool {
        if (!root._noteShown || root.viewMode === "live" || editor.readOnly) return false;
        mdEditor.setSelection(editor.selectionStart, editor.selectionEnd);
        const ok = mdEditor.tableOp(op);
        if (ok) editor.forceActiveFocus();
        return ok;
    }
    function caretInTable(): bool {
        return root._noteShown && root.viewMode !== "live" && mdEditor.tableAnchor(editor.cursorPosition) === editor.cursorPosition
               && editor.length > 0;
    }
    // The caret alone in an empty cell of a table: "/" there is the menu.
    function _caretInEmptyCell(): bool {
        if (editor.selectionStart !== editor.selectionEnd) return false;
        const at = editor.cursorPosition;
        const from = Math.max(0, at - 1024), to = Math.min(editor.length, at + 1024);
        const sub = editor.getText(from, to), rel = at - from;
        const ls = sub.lastIndexOf("\n", rel - 1) + 1;
        let le = sub.indexOf("\n", rel);
        if (le < 0) le = sub.length;
        const line = sub.substring(ls, le), off = rel - ls;
        if (off <= 0 || !/^\s*\|.*\|\s*$/.test(line)) return false;
        const l = line.lastIndexOf("|", off - 1), r = line.indexOf("|", off);
        return l >= 0 && r >= off && line.substring(l + 1, r).trim().length === 0 && mdEditor.tableAnchor(at) >= 0;
    }

    // ── The text column and the code column (dogfood 2026-10-19) ─────
    // settings.notes.textWidth / codeWidth, unscaled; the right edge of each
    // is drawn as a guide and can be dragged (double-click: the default).
    // Settings → Notes has them as numbers too.
    readonly property int textWidthPref: NotesWidth.read(AppController.appSettingsJson, "textWidth", NotesWidth.TEXT_DEFAULT)
    readonly property int codeWidthPref: NotesWidth.read(AppController.appSettingsJson, "codeWidth", NotesWidth.CODE_DEFAULT)
    // The guide lines at those edges (dogfood 2026-10-20): the text's on
    // unless turned off, the code's and tables' off unless turned on.
    readonly property bool textEdgeOn: NotesWidth.readFlag(AppController.appSettingsJson, "textEdge", NotesWidth.TEXT_EDGE_DEFAULT)
    readonly property bool codeEdgeOn: NotesWidth.readFlag(AppController.appSettingsJson, "codeEdge", NotesWidth.CODE_EDGE_DEFAULT)
    // While an edge is dragged: its width so far, -1 when none is.
    property int _dragText: -1
    property int _dragCode: -1
    readonly property var _cols: NotesWidth.columns(notesScroll.width - 48,
                                                    Theme.px(root._dragText >= 0 ? root._dragText : root.textWidthPref),
                                                    Theme.px(root._dragCode >= 0 ? root._dragCode : root.codeWidthPref))
    function writeNotesPref(key: string, value: var) {
        const raw = AppController.appSettingsJson || "";
        let s = {};
        if (raw.length) {
            try { s = JSON.parse(raw); } catch (e) { s = {}; }
        }
        const n = Object.assign({}, s.notes || {});
        if (value === undefined) delete n[key];
        else n[key] = value;
        s.notes = n;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    // Removal uses the same parsed links as the chips. One editor change
    // preserves Undo even when the file is linked in several paragraphs.
    function removeAttachmentRefs(attachmentId) {
        if (root.viewMode === "live") root._blocks.flush();
        const patch = AppController.attachmentRemoval(editor.text, attachmentId);
        if (!patch.count) return 0;
        mdEditor.replaceRange(patch.from, patch.to, patch.text);
        root._refreshAttachments();
        return patch.count;
    }
    // The caret alone on an empty line of the note.
    function _caretOnEmptyLine() {
        if (editor.selectionStart !== editor.selectionEnd) return false;
        const at = editor.cursorPosition;
        return (at === 0 || editor.getText(at - 1, at) === "\n")
            && (at === editor.length || editor.getText(at, at + 1) === "\n");
    }
    // What "/" inserts in the rich editor (a-03); a file is picked and
    // linked where the "/" was.
    property MdSlashMenu _insertMenu: null
    readonly property Component _insertFactory: MdSlashMenu {
        id: noteSlash
        objectName: "notes-slash-menu"
        field: editor
        onFileRequested: {
            noteSlash.dropSlash();
            attachDialog.pick();
        }
        onTableRequested: (op, at) => {
            editor.cursorPosition = Math.max(0, Math.min(at, editor.length));
            root.tableOp(op);
        }
    }
    FileDialog {
        id: attachDialog
        property string owner: ""
        property string note: ""
        property string mode: ""
        property string source: ""
        property int start: 0
        property int end: 0
        fileMode: FileDialog.OpenFiles
        title: I18n.t("att.dialog.title")
        function pick() {
            if (!root._noteShown || editor.readOnly) return;
            root._flushPending();
            owner = AppController.activeProfileId;
            note = AppController.activeNoteId;
            source = editor.text;
            mode = root.viewMode;
            start = editor.selectionStart;
            end = editor.selectionEnd;
            open();
        }
        onAccepted: {
            if (owner !== AppController.activeProfileId || note !== AppController.activeNoteId
                    || mode !== root.viewMode || !root.visible || !root._noteShown || editor.readOnly || editor.text !== source) {
                AppController.showToast(I18n.t("att.import.changed"));
            } else {
                editor.select(start, end);
                root.attachUrls(selectedFiles);
            }
            source = "";
        }
        onRejected: source = ""
    }
    Shortcut {
        sequence: "Ctrl+Shift+A"
        enabled: editor.activeFocus
        onActivated: attachDialog.pick()
    }

    // ── Notes → Импорт (dogfood 2026-10-23 #9) ───────────────────────────
    // A table from a file or the clipboard into a new note or under the
    // cursor; a .md / .txt as a note as it is.
    readonly property bool _canInsertTable: root._noteShown && root.viewMode !== "live" && !editor.readOnly
                                            && AppController.activeNoteId.length > 0
    property string _pickerOwner: ""
    function _pickedHere() {
        if (root._pickerOwner === AppController.activeProfileId && root.visible && !root.docs) return true;
        AppController.showToast(I18n.t("att.import.changed"));
        return false;
    }
    function importTable(what: string) {
        root._pickerOwner = AppController.activeProfileId;
        if (what === "clipboard") root._showTableImport("clipboard");
        else if (what === "log") importLogDialog.open();
        else if (what === "text") {
            if (importTextDialog.requestToken) AppController.showToast(I18n.t("tableImport.loading"));
            else importTextDialog.open();
        }
        else importTableDialog.open();
    }
    function _putImported(md: string, intoCurrent: bool, title: string) {
        if (intoCurrent) {
            root.insertTableMarkdown(md);
            editor.forceActiveFocus();
            return;
        }
        root._flushPending();
        const id = AppController.newNote(title);
        AppController.setNoteBody(id, md);
        root.pageId = "";
        root.shownDoc = null;
        AppController.activeNoteId = id;
    }
    FileDialog {
        id: importTableDialog
        objectName: "notes-import-table-file"
        fileMode: FileDialog.OpenFile
        title: I18n.t("tableImport.title")
        nameFilters: [I18n.t("notes.filter.tables") + " (*.xlsx *.csv *.tsv *.txt *.log)", I18n.t("settings.net.allFiles")]
        onAccepted: if (root._pickedHere()) root._showTableImport(selectedFile)
    }
    function importLog(file: url) {
        attachmentImport.read([file], true, true, files => {
            root._putImported(files[0].ref, false, files[0].name);
            return true;
        });
    }
    FileDialog {
        id: importLogDialog
        objectName: "notes-import-log-file"
        fileMode: FileDialog.OpenFile
        title: I18n.t("notes.import.log")
        nameFilters: [I18n.t("notes.filter.logs") + " (*.log *.LOG *.log.* *.out *.trace *.txt)", I18n.t("settings.net.allFiles")]
        onAccepted: if (root._pickedHere()) root.importLog(selectedFile)
    }
    FileDialog {
        id: importTextDialog
        property string requestToken: ""
        objectName: "notes-import-text-file"
        fileMode: FileDialog.OpenFile
        title: I18n.t("notes.import.asText")
        nameFilters: [I18n.t("notes.filter.text") + " (*.md *.markdown *.txt *.log)", I18n.t("settings.net.allFiles")]
        onAccepted: {
            if (!root._pickedHere()) return;
            if (/\.log$/i.test(String(selectedFile))) {
                root.importLog(selectedFile);
                return;
            }
            importTextDialog.requestToken = AppController.processTableImport(selectedFile, { asText: true }, true).request;
        }
        function receive(result: var): void {
            importTextDialog.requestToken = "";
            if (result.error) AppController.showToast(result.error);
            if (result.markdown) root._putImported(result.markdown, false, String(result.name).replace(/\.[^.]*$/, ""));
        }
    }
    Connections {
        target: AppController
        enabled: importTextDialog.requestToken.length > 0
        function onActiveProfileChanged() { importTextDialog.requestToken = ""; }
        function onTableImportReady(token: string, result: var) {
            if (token === importTextDialog.requestToken) importTextDialog.receive(result);
        }
    }
    property TableImportDialog _tableDialog: null
    function _showTableImport(source) {
        if (!root._tableDialog) root._tableDialog = root._tableFactory.createObject(root);
        root._tableDialog.openFor(source, root._canInsertTable);
    }
    readonly property Component _tableFactory: TableImportDialog {
        id: tableImport
        property string original: ""
        property int first: 0
        property int last: 0
        onAboutToShow: {
            original = canInsert ? editor.text : "";
            first = editor.selectionStart;
            last = editor.selectionEnd;
        }
        onClosed: original = ""
        sameDocument: tableImport.visible && root.visible && root._canInsertTable && editor.text === tableImport.original
        onImported: (md, intoCurrent, title) => {
            if (intoCurrent) editor.select(first, last);
            root._putImported(md, intoCurrent, title);
        }
    }
    // Files dropped anywhere on Notes are linked into the open note.
    DropArea {
        id: noteFileDrop
        objectName: "notes-file-drop"
        enabled: root._canAttach
        anchors.fill: parent
        z: 50
        keys: ["text/uri-list"]
        onEntered: (drag) => { drag.accepted = drag.hasUrls; }
        onDropped: (drop) => {
            if (drop.hasUrls && root.attachUrls(drop.urls) > 0) drop.accept(Qt.CopyAction);
        }
    }
    Rectangle {
        visible: noteFileDrop.containsDrag
        anchors.fill: parent
        z: 49
        color: "transparent"
        border.color: Theme.accent
        border.width: 2
    }

    // What the header calls the open note. m.data() is a call, not something
    // a binding can watch, so it is refreshed when the note or the list moves.
    property string _activeTitle: ""
    property var _sourceFile: ({})
    // The title and Markdown can change independently of the link. Look up
    // the recorded slot on note/calendar changes, never on every keystroke.
    ChangeTick { id: meetingTick; active: root.visible && root._noteShown }
    Connections {
        target: AppController.events
        function onDataChanged() { meetingTick.bump(); }
        function onRowsInserted() { meetingTick.bump(); }
        function onRowsRemoved() { meetingTick.bump(); }
        function onModelReset() { meetingTick.bump(); }
    }
    readonly property var _linkedMeeting: {
        // Use the revision in the result. AOT drops an unused read and
        // misses links registered after the new note became active.
        if (meetingTick.rev < 0 || !meetingTick.active || !root._loadedNoteId
                || root._loadedNoteId !== AppController.activeNoteId
                || root._loadedProfileId !== AppController.activeProfileId) return ({});
        return AppController.meetingForNote(root._loadedNoteId);
    }
    function _openLinkedMeeting() {
        if (!root._linkedMeeting.id) return;
        const note = root._loadedNoteId;
        const owner = root._loadedProfileId;
        root._flushPending();
        if (note !== AppController.activeNoteId || owner !== AppController.activeProfileId) return;
        const current = AppController.meetingForNote(note);
        if (!current.id) {
            meetingTick.bump();
            AppController.showToast(I18n.t("calendar.resultChanged"));
            return;
        }
        root.meetingRequested(current);
    }
    property VaultFileDialog _sourceDialog: null
    readonly property Component _sourceFactory: VaultFileDialog {}
    function _refreshSource() {
        root._sourceFile = AppController.vaultFileInfo(AppController.activeNoteId);
    }
    property var _activeUpdated: null
    function _refreshTitle() {
        const m = AppController.notes;
        const row = m.indexOfId(AppController.activeNoteId);
        if (row < 0 || !root._sourceFile.path || root._loadedNoteId !== AppController.activeNoteId) root._refreshSource();
        root._activeTitle = row >= 0 ? String(m.data(m.index(row, 0), m.roleOf("title")) || "") : "";
        root._activeUpdated = row >= 0 ? m.data(m.index(row, 0), m.roleOf("updated")) : null;
    }
    Connections {
        target: AppController.notes
        function onDataChanged(first, last, roles) {
            const renamed = !roles || !roles.length || roles.includes(AppController.notes.roleOf("title"))
                            || roles.includes(AppController.notes.roleOf("folder"));
            if (renamed) root._acNotes = null;
            if (renamed || !root._persisting) root._incomingDirty = true;
            root._refreshTitle();
        }
        function onModelReset() { root._incomingDirty = true; root._acNotes = null; root._refreshTitle(); root._refreshSource(); meetingTick.bump() }
        function onRowsInserted() { root._incomingDirty = true; root._acNotes = null }
        function onRowsRemoved() { root._incomingDirty = true; root._acNotes = null; root._refreshTitle() }
    }
    Connections {
        target: AppController.tasks
        enabled: !!root._acTasks || !root._incomingDirty
        function onDataChanged() { root._incomingDirty = true; root._acTasks = null }
        function onModelReset() { root._incomingDirty = true; root._acTasks = null }
        function onRowsInserted() { root._incomingDirty = true; root._acTasks = null }
        function onRowsRemoved() { root._incomingDirty = true; root._acTasks = null }
    }
    Connections {
        target: AppController
        function onVaultFileChanged() { root._refreshSource(); }
        function onCalendarTimeZoneChanged() { meetingTick.bump(); }
        // A newly created note becomes active before its link is registered.
        function onOpenNoteRequested(id) { if (id === root._loadedNoteId) meetingTick.bump(); }
        function onActiveNoteChanged() {
            if (!root.docs) root.pageId = "";
            root._refreshTitle();
            root._refreshSource();
            findBar.dismiss();
        }
    }

    // Ctrl+F replaces the metadata while searching. Overlaying the first
    // line hid the selected heading, especially with the split preview.
    NoteFindBar {
        id: findBar
        parent: noteMetaSlot
        maxWidth: noteMetaSlot.width
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        editor: editor
        flickable: notesScroll
        onRevealMatch: offset => root._queueSearchSync(offset)
    }
    function _queueSearchSync(offset) {
        if (!root._preview || !root._preview.visible || root._preview.width <= 0
                || root._preview.height <= 0 || !root._preview.count || offset < 0) return;
        root._syncOwner = "editor";
        syncRelease.restart();
        // Keep this separate from queued scrolls, which Qt coalesces by method.
        Qt.callLater(root._syncSearchResult, offset);
    }
    readonly property bool _findOn: root._noteShown && root.viewMode !== "live"
    on_FindOnChanged: if (!root._findOn) findBar.dismiss()

    // "notes" or "docs" (Main binds it to the view): the same screen shows
    // the notes, or the pages, snippets, links and contacts. Each keeps what
    // it had open: back in Docs, the page left there is open again.
    property string mode: "notes"
    readonly property bool docs: root.mode === "docs"
    property string _docsPage: ""
    function _savedPage() {
        const id = AppController.activeDocPageId;
        return id && AppController.docPages.indexOfId(id) >= 0 ? id : "";
    }
    property string docTab: "page"
    // Keep an unfinished form when moving between Docs tabs and Notes.
    property bool _pagePending: false
    readonly property bool _creatingPage: root.docs && root.docTab === "page" && root._pagePending
    // The page, draft and snippet editors are a single workspace. Keep a
    // visited workspace for parked drafts and each page's cursor history.
    readonly property var _documents: docsHost.item
    readonly property bool pageDirty: root._pagePending && !!root._documents && !!root._documents.draft && root._documents.draft.dirty
    // A profile may change outside this view (capture, command palette, hotkeys).
    // Only the owner sees its forms. Never persist uncommitted text to disk.
    property string _draftOwner: ""
    property var _parked: ({})
    readonly property bool docsDirty: root.pageDirty || notesList.docsDirty || Object.keys(root._parked).length > 0
    DiscardPrompt { id: pageDiscard; objectName: "docs-page-discard" }
    DiscardPrompt {
        id: exitDiscard
        objectName: "docs-exit-discard"
        fact: I18n.t("docs.exitDrafts")
    }
    function leavePage(next) {
        if (root.pageDirty) pageDiscard.ask(() => { root._pagePending = false; next(); });
        else { root._pagePending = false; next(); }
    }
    function settleDocs(next) {
        if (!root.docsDirty) { next(); return; }
        // A later editor or the final quit guard can still cancel exit.
        // Uncommitted forms stay in memory until the window actually dies.
        exitDiscard.ask(next);
    }
    property bool _showDocList: false
    readonly property bool _narrowDocs: root.docs && root.width < Theme.px(545)
    onModeChanged: {
        if (!root._loadedOnce) return;
        root._flushPending();
        root.shownDoc = null;
        if (!requestedFilter) notesList.setFilter("");
        // mode, not docs: the binding may not have caught up yet.
        if (root.mode === "docs") {
            docsHost.active = true;
            root._docsPage = root._savedPage();
            root.pageId = root.docTab === "page" ? root._docsPage : "";
        } else {
            if (root.docTab === "page") root._docsPage = root.pageId;
            root.pageId = "";
        }
    }
    Connections {
        target: AppController
        function onProfilesChanged() {
            const saved = Object.assign({}, root._parked);
            for (const id of Object.keys(saved))
                if (!AppController.profiles.some(p => p.id === id)) delete saved[id];
            root._parked = saved;
        }
        function onActiveProfileChanged() {
            const id = AppController.activeProfileId;
            if (id === root._draftOwner) return; // rename or recolour
            const saved = Object.assign({}, root._parked);
            if ((root.pageDirty || notesList.docsDirty) && AppController.profiles.some(p => p.id === root._draftOwner))
                saved[root._draftOwner] = { page: root.pageDirty ? root._documents.draft.snapshot() : null,
                                           forms: notesList.snapshotDrafts(), tab: root.docTab };
            const returning = saved[id];
            delete saved[id];
            root._parked = saved;
            root._draftOwner = id;
            pageDiscard.close();
            exitDiscard.close();
            root._pagePending = false;
            root._docsPage = root._savedPage();
            root.shownDoc = null;
            notesList.resetDrafts();
            notesList.collapsedPages = [];
            notesList.setFilter("");
            root._showDocList = false;
            root.docTab = returning ? returning.tab : "page";
            root.pageId = root.docs && root.docTab === "page" ? root._docsPage : "";
            notesList.loadMode();
            if (returning) {
                if (returning.page) {
                    notesList.pages = notesList._pageTree();
                    docsHost.active = true;
                    root._documents.ensureDraft().restore(returning.page);
                    root._pagePending = true;
                }
                notesList.restoreDrafts(returning.forms);
            }
        }
    }
    function selectDocTab(kind) {
        if (kind === root.docTab) {
            root._showDocList = true;
            return;
        }
        root._flushPending();
        if (root.docTab === "page") root._docsPage = root.pageId;
        root.shownDoc = null;
        root.docTab = kind;
        root.pageId = kind === "page" ? root._docsPage : "";
        root._showDocList = true;
    }
    function startPage(parentId, edit, id) {
        if (root.pageDirty) {
            root.leavePage(() => root.startPage(parentId, edit, id));
            return;
        }
        root.selectDocTab("page");
        root._flushPending();
        notesList.rebuildNow();
        const page = edit ? notesList.pages.find(p => p.id === (id || root.pageId)) : null;
        if (edit && !page) return;
        docsHost.active = true;
        const draft = root._documents.ensureDraft();
        root._pagePending = true;
        root._showDocList = false;
        draft.start(page ? page.id : "", page ? page.name : "", page ? page.parentId : parentId);
    }
    function startLink() {
        root.selectDocTab("ref");
        notesList.newLink();
    }
    // The note on screen: in Notes, while no page is open.
    readonly property TaskNotePane _taskPane: taskReader.item as TaskNotePane
    readonly property bool _noteShown: !root.docs && root.pageId.length === 0 && !root._taskPane && !notesList.taskScope

    // ── A page of the Docs catalogue, open in the document ───────────
    // Empty: the active note is shown (Notes) or the empty line (Docs).
    // Set from the list or from Ctrl+K.
    property string pageId: ""
    // The keyboard goes with the page: it stayed on the hidden note, and
    // Return then typing wrote into that note (IDIOT-KNOW-2).
    function openPage(id) {
        if (id && AppController.docPages.indexOfId(id) < 0) {
            AppController.showToast(I18n.t("cmd.missingDocument"));
            return;
        }
        if (root.pageDirty) {
            root.leavePage(() => root.openPage(id));
            return;
        }
        root._flushPending();
        if (root.mode === "docs") root.selectDocTab("page");
        root._pagePending = false;
        root._showDocList = false;
        root.shownDoc = null;
        root.pageId = id;
        if (root.mode === "docs") {
            if (root.pageId) AppController.activeDocPageId = root.pageId;
            notesList.revealPage(root.pageId);
            root.takeFocus();
        } else if (root._documents && root._documents.page) root._documents.page.focusEditor();
    }
    // A selected snippet follows the actual entry, even when a sibling
    // above it is removed or the catalogue order changes during sync.
    property var shownDoc: null
    readonly property var shownDocData: root.docs ? notesList.resolveSnippet(root.shownDoc) : null
    readonly property string shownKey: root.shownDocData ? "snippet:" + root.shownDocData.idx : ""
    function _showCatalogHit(hit) {
        if (!root.docs || AppController.activeProfileId !== hit.profileId) return;
        const r = notesList.catalogItem(hit.id);
        if (!r) {
            AppController.showToast(I18n.t("cmd.missingDocument"));
            return;
        }
        root.selectDocTab(r.kind);
        notesList.revealCatalogItem(hit.id);
        // Selecting a link or contact must not launch a website or copy
        // a handle. The selected row can now be opened with Enter.
        if (r.kind !== "snippet") return;
        root.showDoc(r);
        if (hit.offset < 0 || !hit.length) return;
        Qt.callLater(function() {
            const live = root.shownDocData;
            if (!live || live.catalogKey !== hit.id || live.code !== r.code || AppController.activeProfileId !== hit.profileId) return;
            const end = Math.min(root._documents.snippetSource.length, hit.offset + hit.length);
            if (hit.offset >= end) return;
            if (hit.matchText && root._documents.snippetSource.text.slice(hit.offset, end).toLowerCase().replace(/ё/g, "е") !== hit.matchText)
                return;
            root._documents.snippetSource.select(hit.offset, end);
            root._documents.find.revealPosition(hit.offset, end - hit.offset);
        });
    }
    function showDoc(r) {
        root._flushPending();
        root.selectDocTab("snippet");
        root._showDocList = false;
        root.pageId = "";
        const changed = !root.shownDocData || root.shownDocData.catalogKey !== r.catalogKey;
        root._documents.snippet.active = true;
        root.shownDoc = notesList.snapshotSnippet(r);
        if (changed) {
            root._documents.snippetSource.cursorPosition = 0;
            root._documents.find.flickable.contentX = 0;
            root._documents.find.flickable.contentY = 0;
        }
        root._documents.snippetSource.forceActiveFocus();
    }
    property var _pageUpdated: null
    function _refreshPage() {
        const m = AppController.docPages;
        const row = root.pageId.length > 0 ? m.indexOfId(root.pageId) : -1;
        root._pageUpdated = row >= 0 ? m.data(m.index(row, 0), m.roleOf("updated")) : null;
        if (root.pageId.length > 0 && row < 0) root.pageId = "";
    }
    onPageIdChanged: {
        if (root.pageId && docsHost) {
            docsHost.active = true;
            root._documents.ensurePage();
        }
        _refreshPage();
        linksTimer.restart();
    }
    Connections {
        target: AppController.docPages
        function onDataChanged() { root._refreshPage() }
        function onModelReset() { root._refreshPage() }
        function onRowsRemoved() { root._refreshPage() }
    }

    // ── The line above the title (DG-071) ────────────────────────────
    // "Заметка · изменена 5 мин назад" (bold), "изменена 5 мин назад"
    // (quiet). Pure: the clock is passed in, so a test can pin it.
    function agoText(when, now) {
        if (!when) return "";
        const t = new Date(when).getTime();
        if (isNaN(t)) return "";
        const min = Math.floor((now.getTime() - t) / 60000);
        if (min < 1) return I18n.t("know.ago.now");
        if (min < 60) return I18n.t("know.ago.min").arg(min);
        const hours = Math.floor(min / 60);
        if (hours < 24) return I18n.t("know.ago.hours").arg(hours);
        const days = Math.floor(hours / 24);
        if (days === 1) return I18n.t("know.ago.yesterday");
        return I18n.t("know.ago.date").arg(I18n.fmtDate(new Date(t)));
    }
    property date _now: new Date()
    Timer {
        interval: 30000
        repeat: true
        running: noteMeta.visible && AppController.appActive && (root.pageId ? !!root._pageUpdated
            : root._noteShown && !!root._activeUpdated && (!root._blankDraft || root.viewMode === "live"))
        onRunningChanged: if (running) root._now = new Date()
        onTriggered: root._now = new Date()
    }
    readonly property bool _blankDraft: root._noteShown && !editor.length && !!AppController.activeNoteId
            && AppController.isFreshNote(AppController.activeNoteId)
    readonly property string _metaLine: {
        const page = root.pageId.length > 0;
        if (root.docs && !page) return "";
        // No note at all: no lonely "Note" over an empty pane (A4-25).
        if (!page && AppController.activeNoteId.length === 0) return "";
        if (!page && root._blankDraft && root.viewMode !== "live") return I18n.t("notes.newNote");
        const ago = root.agoText(page ? root._pageUpdated : root._activeUpdated, root._now);
        const edited = ago.length > 0 ? I18n.t("know.edited").arg(ago) : "";
        // The keyboard on the drawn document, not in its text: the line
        // says how to write (A4-4).
        const reading = page ? root._documents && root._documents.page && root._documents.page.liveEditor.documentFocused
                             : root.viewMode === "live" && root._blocks && root._blocks.documentFocused;
        const hint = reading ? I18n.t("know.hint.write") : "";
        let out = edited;
        if (!Style.quiet) {
            const kind = I18n.t(page ? "know.kind.page" : "know.kind.note");
            out = edited.length > 0 ? kind + " · " + edited : kind;
        }
        return hint.length === 0 ? out : out.length > 0 ? out + " · " + hint : hint;
    }
    // Where the document starts: the sheet's 44 px from the list, of which
    // the drawn note's own side margin is 24.
    readonly property int _mdSide: 24
    readonly property bool _short: root.height < Theme.px(580)
    readonly property bool _tightDocument: docColumn.width < Theme.px(530) || root._short
    readonly property int _docInset: Style.quiet ? Theme.px(4) : root._tightDocument ? Theme.spMd : Theme.px(20)

    // The list of notes beside the editor. "auto" shows it when there is room
    // for both; the toggle (and Ctrl+Alt+L) pins it open or shut. At 1440 px
    // with the right panel open it used to be hidden with no way back, which
    // left no way to reach another note at all.
    property string _listPref: "auto"
    readonly property bool _emptyPages: root.docs && root.docTab === "page" && !root.pageId && !notesList.pages.length && !notesList.filter
    readonly property bool _listShown: root.docs
        ? !root._emptyPages && (!root._narrowDocs || root._showDocList || (!root.pageId && !root._creatingPage && !root.shownDocData))
        : _listPref === "auto" ? root.width > Theme.px(560) : _listPref === "shown"
    function toggleList() {
        if (root.docs) root._showDocList = !root._listShown;
        else root._listPref = root._listShown ? "hidden" : "shown";
    }

    // KeyRouter owns letters and two-stroke commands, including the first
    // letter of a prefix. A function key such as F2 still works in text.
    readonly property var _shortcutChords: {
        const chords = Object.create(null);
        for (const binding of AppController.shortcuts) {
            if (!binding.id.startsWith("notes.")) continue;
            const seq = binding.sequence;
            if (seq && (!KeyRules.isRouterSequence(seq) || /^(Shift\+)?F([1-9]|[12]\d|3[0-5])$/.test(seq)))
                chords[binding.id] = seq;
        }
        return chords;
    }
    function _kbd(id: string): string {
        return root._shortcutChords[id] || "";
    }

    // The notes.* catalog actions, for the command palette: the same thing the
    // keys bound below do (SHELL-1). `cmd` is the id without "notes.".
    function runNotesCommand(cmd) {
        // notes.table.rowAbove …: the table under the caret.
        if (cmd.indexOf("table.") === 0) {
            root.tableOp(cmd.slice(6));
            return;
        }
        switch (cmd) {
        case "new":        root.newNoteAndEdit(); break;
        case "next":       root.stepNote(1); break;
        case "prev":       root.stepNote(-1); break;
        case "rename":     root.renameShown(); break;
        case "toggleList": root.toggleList(); break;
        // From the palette there is no Ctrl to hold: straight to the note.
        case "recent":     root._openRecent(1); break;
        case "recentBack": root._openRecent(-1); break;
        case "close":      root.closeNote(); break;
        default:           console.warn("notes: no command");
        }
    }

    // The keys that take focus out of the editor (SHELL-18). True when the
    // key was one of them and focus has moved.
    function _leaveEditorKey(field: Item, key: int, modifiers: int): bool {
        const mods = modifiers & ~Qt.KeypadModifier;
        if (key === Qt.Key_Escape && mods === Qt.NoModifier) {
            if (findBar.visible) { findBar.close(); return true; }
            if (root._listShown) {
                notesList.focusList();
            } else {
                const prev = field.nextItemInFocusChain(false);
                if (prev) prev.forceActiveFocus(Qt.BacktabFocusReason);
            }
            return true;
        }
        const ctrlTab = (key === Qt.Key_Tab || key === Qt.Key_Backtab) && (mods & ~Qt.ShiftModifier) === Qt.ControlModifier;
        // Main handles custom bindings. Release F6 when its default was changed or cleared.
        const f6 = key === Qt.Key_F6 && (mods & ~Qt.ShiftModifier) === Qt.NoModifier
                && ((mods & Qt.ShiftModifier) ? AppController.shortcutFor("region.prev") === "Shift+F6"
                                              : AppController.shortcutFor("region.next") === "F6");
        if (!ctrlTab && !f6) return false;
        AppController.noteFeatureUsed("notesRegions");
        const back = key === Qt.Key_Backtab || (mods & Qt.ShiftModifier) !== 0;
        // Ctrl+Tab is the recent notes (dogfood 2026-10-20), here too when
        // the key reaches the text before the Shortcut; F6 still moves on.
        if (ctrlTab && root._recentKeysOn) {
            const keyText = back ? "Ctrl+Shift+Tab" : "Ctrl+Tab";
            if (root._kbd("notes.recent") === keyText) { root.switchRecent(1); return true; }
            if (root._kbd("notes.recentBack") === keyText) { root.switchRecent(-1); return true; }
        }
        const next = field.nextItemInFocusChain(!back);
        if (next) next.forceActiveFocus(back ? Qt.BacktabFocusReason : Qt.TabFocusReason);
        return true;
    }

    // ── Recent notes (dogfood 2026-10-20) ───────────────────────────
    // Ctrl+Tab / Ctrl+Shift+Tab: the switcher, held like a browser's.
    function switchRecent(direction: int) {
        if (root.docs) return;
        const seq = root._kbd(direction < 0 ? "notes.recentBack" : "notes.recent");
        let mods = 0;
        if (/(^|\+)Ctrl\+/.test(seq)) mods |= Qt.ControlModifier;
        if (/(^|\+)Alt\+/.test(seq)) mods |= Qt.AltModifier;
        if (/(^|\+)Meta\+/.test(seq)) mods |= Qt.MetaModifier;
        noteSwitcher.start(direction, mods);
    }
    // The next or previous note in the list's order (Ctrl+PgDn / PgUp, Alt
    // ↓ / ↑). From the text the keyboard stays in the text: the draft is
    // saved on the way out (onAboutToChangeActiveNote) and the caret goes
    // back to where it was in the note last time.
    property var _caretByNote: ({})
    function stepNote(delta: int) {
        if (root._taskPane || notesList.taskScope) {
            const editing = root._taskPane && root._taskPane.buffer.editor.activeFocus;
            notesList.step(delta);
            if (editing && root._taskPane) root._taskPane.editHit();
            return;
        }
        if (root.docs) {
            if (!root._listShown) root._showDocList = true;
            if (!notesList.listFocused) notesList.focusList();
            notesList.step(delta);
            return;
        }
        const inText = editor.activeFocus || (root._blocks && root._blocks.editor.activeFocus);
        // Alt+arrows cycle through editable notes, even when the task
        // group is open. Plain arrows in the list also visit task rows.
        notesList.step(delta, true);
        if (!inText || root.pageId.length > 0) return;
        if (root.viewMode === "live") {
            root._blocks.focusEnd();
            return;
        }
        editor.forceActiveFocus();
        root._restoreCaret();
    }
    // "Alt ↑" / "Alt ↓" beside the neighbouring notes while Alt alone is held
    // (a moment, so Alt+Tab does not flash them); AltGr is Ctrl+Alt and types.
    property bool _altHeld: false
    readonly property bool _windowActive: Window.active
    on_WindowActiveChanged: if (!root._windowActive) root._altHeld = false
    Timer {
        id: altHintDelay
        interval: 250
        onTriggered: root._altHeld = true
    }
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Alt && (event.modifiers & ~(Qt.AltModifier | Qt.KeypadModifier)) === 0) {
            if (!event.isAutoRepeat && !root._altHeld) altHintDelay.restart();
        } else if (!(event.modifiers & Qt.AltModifier)) {
            altHintDelay.stop();
            root._altHeld = false;
        }
    }
    Keys.onReleased: (event) => {
        if (event.key !== Qt.Key_Alt) return;
        altHintDelay.stop();
        root._altHeld = false;
    }
    // Saving a note or moving the caret is activity. Rendering a new preview,
    // changing profiles or an external file refresh is not.
    property bool _workedInNote: false
    function _noteActivity() {
        if (root._reloading || !root.visible || !root._noteShown || !root._loadedOnce
                || root._loadedProfileId !== AppController.activeProfileId || root._loadedNoteId !== AppController.activeNoteId) return;
        root._workedInNote = true;
        rememberNote.restart();
    }
    Timer { id: rememberNote; interval: 450; onTriggered: root._rememberCaret() }
    function _rememberCaret() {
        rememberNote.stop();
        const promote = root._workedInNote;
        root._workedInNote = false;
        if (!root._loadedNoteId || !root._loadedProfileId) return;
        const blocks = root.viewMode === "live";
        const key = JSON.stringify([root._loadedProfileId, root._loadedNoteId, blocks]);
        if (blocks) {
            const mark = root._blocks && root._blocks.caretMark();
            if (!mark) return;
            root._caretByNote[key] = mark;
        } else {
            if (!root._noteShown) return;
            const anchor = editor.cursorPosition === editor.selectionStart ? editor.selectionEnd : editor.selectionStart;
            root._caretByNote[key] = Object.assign(WorkContext.caret(editor), { anchor:anchor, y:notesScroll.contentY,
                selected: anchor === editor.cursorPosition ? "" : Qt.md5(editor.selectedText) });
        }
        if (!promote || root._loadedProfileId !== AppController.activeProfileId || root._loadedNoteId !== AppController.activeNoteId) return;
        const ref = WorkContext.history.identify("note", root._loadedNoteId);
        WorkContext.history.remember(ref, Object.assign({blocks:blocks}, root._caretByNote[key]));
    }
    function _restoreCaret() {
        const blocks = root.viewMode === "live";
        const key = JSON.stringify([AppController.activeProfileId, AppController.activeNoteId, blocks]);
        let pos = root._caretByNote[key];
        if (!pos) {
            const saved = WorkContext.history.read("note", AppController.activeNoteId).position;
            if (!saved || !!saved.blocks !== blocks) return false;
            if (!blocks) {
                if (!root._noteShown || !WorkContext.restoreCaret(editor, saved)) return false;
                notesScroll.contentY = Math.max(0, Math.min(saved.y || 0, notesScroll.contentHeight - notesScroll.height));
                return true;
            }
            pos = saved;
        }
        if (!pos) return false;
        if (blocks) return !!root._blocks && root._blocks.restoreCaret(pos);
        if (!root._noteShown) return false;
        let caret = Math.min(pos.caret, editor.length);
        const anchor = Math.min(pos.anchor, editor.length);
        if (pos.selected && pos.selected === Qt.md5(editor.getText(Math.min(anchor, caret), Math.max(anchor, caret))))
            editor.select(anchor, caret);
        else {
            // A file may have changed while another note was open. Do not
            // let the next keystroke overwrite a different selection.
            if (caret > 0 && caret < editor.length) {
                const prev = editor.getText(caret - 1, caret).charCodeAt(0);
                if (prev >= 0xd800 && prev <= 0xdbff) --caret;
            }
            editor.cursorPosition = caret;
        }
        notesScroll.contentY = Math.max(0, Math.min(pos.y, notesScroll.contentHeight - notesScroll.height));
        return true;
    }
    function _openRecent(direction: int) {
        if (root.docs) return;
        const ids = AppController.recentNoteIds();
        if (ids.length < 2) return;
        root._openNoteFromKeys(direction < 0 ? ids[ids.length - 1] : ids[1]);
    }
    function _openNoteFromKeys(id: string) {
        if (id && AppController.notes.indexOfId(id) < 0) return;
        root._flushPending();
        notesList.leaveTaskNotes();
        AppController.activeNoteId = id;
        if (root.viewMode !== "live" && root._restoreCaret()) editor.forceActiveFocus();
        else root._focusEditor(false);
    }
    // Ctrl+W: the note closes as a tab does — back to the one opened before.
    // An empty new note goes with it; a note with text stays in the list.
    function closeNote() {
        if (root.docs) return;
        if (root._taskPane || notesList.taskScope) { notesList.leaveTaskNotes(); return; }
        const cur = AppController.activeNoteId;
        const ids = AppController.recentNoteIds();
        let prev = "";
        for (let i = 0; i < ids.length; i++) {
            if (ids[i] !== cur) { prev = ids[i]; break; }
        }
        if (!prev && !cur) return;
        root._openNoteFromKeys(prev);
    }

    // F2: the document on screen, a page or the note (IDIOT-KNOW-4). A page
    // can be open on either screen.
    function renameShown() {
        if (root._taskPane || notesList.taskScope) return;
        if (notesList.renameFromList()) return;
        if (root.pageId.length > 0) notesList.renamePage(root.pageId);
        else if (!root.docs && AppController.activeNoteId.length > 0) notesList.renameActive();
    }

    // Both the plus and the keyboard save the previous document before a
    // fresh one becomes active. In Docs the current catalogue owns Ctrl+N.
    function newNoteAndEdit() {
        root._flushPending();
        notesList.leaveTaskNotes();
        if (root.docs) {
            if (root.docTab === "ref") root.startLink();
            else if (root.docTab === "page") notesList.newPage();
            else notesList.editItem(root.docTab, { idx: -1 });
            return;
        }
        root.pageId = "";
        root.shownDoc = null;
        notesList.setFilter("");
        AppController.newNote();
        root._focusNewNote();
    }
    function _switchNoteMode(next) {
        if (!root._noteShown) return;
        const changeEditor = (root.viewMode === "live") !== (next === "live");
        if (changeEditor) root._rememberCaret();
        root._flushPending();
        root.viewMode = next;
        root.takeFocus();
        if (changeEditor) root._restoreCaret();
    }
    // A new note opens on its title, selected: what is typed names it, and
    // the caret after "# Untitled note" made it "Untitled noteStandup"
    // (PERSONA-20, IDIOT-KNOW-9).
    function _focusNewNote() {
        if (!root._canTypeHere()) return;
        if (root.viewMode === "live") {
            if (AppController.notesState.length === 0) root._blocks.focusForTyping();
            else root._blocks.editTitle();
            return;
        }
        editor.forceActiveFocus();
        const head = editor.getText(0, Math.min(editor.length, 256));
        const nl = head.indexOf("\n");
        const firstLine = nl >= 0 ? head.substring(0, nl) : head;
        const m = /^(#{1,6}\s+)(.*)$/.exec(firstLine);
        if (m && m[2].length > 0) editor.select(m[1].length, m[1].length + m[2].length);
        else editor.cursorPosition = editor.length;
    }
    function _focusSource(resume: bool) {
        const keep = resume && editor.hasLocation;
        editor.forceActiveFocus();
        if (!keep && !root._restoreCaret()) {
            editor.cursorPosition = AppController.isFreshNote(AppController.activeNoteId) ? editor.length : 0;
            if (editor.cursorPosition === 0) notesScroll.contentY = 0;
        }
    }
    // A first visit starts at the end. Returning from the list with Enter
    // keeps the caret in the line the user was editing before pressing Esc.
    function _focusEditor(resume: bool) {
        if (root._taskPane) { root._taskPane.editHit(); return; }
        const owner = AppController.activeProfileId;
        const note = AppController.activeNoteId;
        const page = root.pageId;
        Qt.callLater(function () {
            if (!root.visible || root._taskPane || owner !== AppController.activeProfileId || root.pageId !== page
                    || (!page && note !== AppController.activeNoteId) || root._focusInPopup) return;
            if (root.docs && (!root._documents || !root._documents.page || !root._documents.page.visible || !root.pageId)) {
                root.takeFocus();
                return;
            }
            if (root.pageId.length > 0) {
                root._documents.page.focusEditor();
                return;
            }
            if (root.viewMode === "live") {
                root._blocks.focusEnd();
                return;
            }
            root._focusSource(resume);
        });
    }
    // Both live edits and external changes are one source edit. A separate
    // removal and insertion exposed half a change to the preview and Undo.
    function _replaceSource(next, external) {
        const old = editor.text;
        if (old === next) return;
        const span = Source.changedSpan(old, next);
        const p = span.first, s = span.tail;
        const inserted = next.substring(p, next.length - s);
        const caret = editor.cursorPosition;
        const anchor = caret === editor.selectionStart ? editor.selectionEnd : editor.selectionStart;
        if (!mdDocument.replaceRange(editor.textDocument, p, old.length - s, inserted))
            editor.text = next;
        if (!external) return;
        if (Math.max(caret, anchor) <= p) editor.select(anchor, caret);
        else if (Math.min(caret, anchor) >= old.length - s) {
            const delta = editor.length - old.length;
            editor.select(anchor + delta, caret + delta);
        } else editor.cursorPosition = Math.max(p, editor.length - s);
    }
    function _canTypeHere() {
        return root.visible && root.enabled && root._noteShown && !root._focusInPopup
                && root._loadedOnce && root._loadedProfileId === AppController.activeProfileId
                && root._loadedNoteId === AppController.activeNoteId && root._loadedNoteId.length > 0
                && (root.viewMode === "live" ? !!root._blocks : editor.visible && !editor.readOnly);
    }
    // A direct keyboard switch resumes the insertion point. Restoring an old
    // selection here would let the first queued character replace that text.
    function focusForTyping() {
        if (!root._canTypeHere() || root._lineJumpPending()) return false;
        notesList.reclaimFocus();
        if (root.viewMode === "live") return root._blocks.focusForTyping();
        root._focusSource(true);
        editor.deselect();
        return editor.activeFocus;
    }
    // Where the keyboard goes when the view is switched to (PERA-5): the
    // editor, caret where it was left; in preview there is nothing to type
    // into, so the notes list.
    // Onto the drawn document, as every other view and the task document
    // take the keyboard: the keymap's chords are keys there and ↵ opens the
    // text. In the text, g n then g t wrote "gt" into the note (A4-4). A
    // letter that is no key still lands in the note (IDIOT-KNOW-6), and a
    // bare "u" never reaches a change made on another screen (IDIOT-KNOW-5,
    // undoKeyLive). An open page is the document on screen.
    // A search result returns to its line. A new note is ready for typing.
    function arrive() {
        if (root._lineJumpPending()) return;
        // Going to Notes opened a new, empty note: the caret goes in it, not
        // back to the list the keyboard was on last time (dogfood 2026-10-20).
        // The drawn (live) note keeps the keyboard on the document, where a
        // letter typed writes into it and the keymap's chords stay keys.
        if (root._noteShown && root.viewMode !== "live" && AppController.isFreshNote(AppController.activeNoteId)) {
            notesList.reclaimFocus();
            root._focusEditor(false);
            return;
        }
        root.takeFocus();
        if (root.requestedHit || root.pageId.length > 0) return;
        // A first visit to an existing note is a reading action. A saved
        // place or a search hit takes precedence over the beginning.
        if (editor.activeFocus && !root._restoreCaret()) {
            editor.cursorPosition = 0;
            notesScroll.contentY = 0;
        }
    }
    function takeFocus() {
        if (root.docs && !docColumn.visible) { notesList.focusList(); return; }
        if (root._creatingPage) { root._documents.draft.resume(); return; }
        if (root._emptyPages) {
            const action = root._firstStop(root._documents.empty);
            if (action) action.forceActiveFocus(Qt.TabFocusReason);
            else root.forceActiveFocus();
            return;
        }
        if (notesList.reclaimFocus()) return;
        if (notesList.taskScope && !root._taskPane) { notesList.focusFilter(); return; }
        if (root._taskPane) {
            if (root._listShown) notesList.focusList();
            else root._taskPane.buffer.focusDocument();
            return;
        }
        if (root.pageId.length > 0) root._documents.page.focusDocument();
        else if (root.viewMode === "live" && root._noteShown) root._blocks.focusDocument();
        else if (root.viewMode !== "preview" && root._noteShown) editor.forceActiveFocus();
        else if (root._listShown) notesList.takeFocus();
        else root.forceActiveFocus();
    }
    // The drawn editor on screen (a page's or the note's), or null.
    function _shownLive() {
        if (root._taskPane) return root._taskPane.buffer;
        if (root.docs && (!root._documents || !root._documents.page || !root._documents.page.visible)) return null;
        if (root.pageId.length > 0) return root._documents.page.liveEditor;
        if (root.viewMode === "live" && root._noteShown) return root._blocks;
        return null;
    }
    // The keymap's bare "u" (Main asks): on the drawn document the
    // document's own edit first; past that, only what was done to notes and
    // pages. A change made on a screen not in sight is Ctrl+Z's, which says
    // what it took back (IDIOT-KNOW-5).
    function undoKeyLive() {
        const ed = root._shownLive();
        if (ed && ed.documentFocused && ed.canUndoHere) return true;
        return AppController.hasPendingUndo && AppController.undoIsKnowledgeOnly();
    }
    // On the drawn note the bare key is always the note's: with nothing of
    // its own to take back and a change elsewhere on top, "u" was typed into
    // the note as a letter (VB5-R1). It stays a key, and says so.
    function undoKeyOwned() {
        const ed = root._shownLive();
        return !!ed && ed.documentFocused && !ed.readOnly;
    }
    // False when nothing was taken back (Main says why). `ctrlZ`: Ctrl+Z
    // itself, which past the note's own edits takes back the app's last step
    // wherever it was made, and says so with a Redo (dogfood 2026-10-30);
    // the bare "u" keeps to notes and pages.
    function undoKey(ctrlZ) {
        const ed = root._shownLive();
        if (ed && ed.documentFocused && ed.undoHere()) return true;
        if (ctrlZ === true) {
            if (!AppController.hasPendingUndo) return false;
            AppController.undoPastDocument();
            return true;
        }
        if (!AppController.hasPendingUndo || !AppController.undoIsKnowledgeOnly()) return false;
        AppController.undo();
        return true;
    }
    // F6 walks the parts of the screen (Main asks, A4-27): the list, the
    // document, the links beside it. `entering`: F6 has just come in from
    // the sidebar or the header — the first part, the last going back.
    // Returns the part that took the keyboard, or null where F6 leaves.
    function _firstStop(it) {
        if (!it || !it.visible || it.enabled === false) return null;
        if (it.activeFocusOnTab === true) return it;
        const kids = it.children;
        for (let i = 0; i < kids.length; i++) {
            const r = root._firstStop(kids[i]);
            if (r) return r;
        }
        return null;
    }
    function _regionParts() {
        const out = [];
        if (root._listShown) out.push(notesList);
        if (root._taskPane) out.push(taskReader);
        if (docColumn.visible) out.push(docColumn);
        const links = linksPane.visible ? linksPane : sourceLinks;
        if (root._firstStop(links)) out.push(links);
        return out;
    }
    function stepRegion(dir, entering) {
        const parts = root._regionParts();
        let i;
        if (entering) {
            i = dir > 0 ? 0 : parts.length - 1;
        } else {
            let at = -1;
            for (let p = root.Window.activeFocusItem; p && at < 0; p = p.parent)
                at = parts.indexOf(p);
            if (at < 0) return null;
            i = at + dir;
            if (i < 0 || i >= parts.length) return null;
        }
        const part = parts[i];
        if (part === notesList) notesList.focusList();
        else if (part === taskReader && root._taskPane) root._taskPane.buffer.focusDocument();
        else if (part === linksPane || part === sourceLinks) root._firstStop(part).forceActiveFocus(Qt.TabFocusReason);
        else root.takeFocus();
        return part;
    }
    // The cursor keys (APP-276): j / k (↑ ↓) walk the list of notes, Enter
    // opens the note to write in. Only while the focus is not in the text,
    // where a letter is a letter.
    function moveCursor(dx, dy) {
        if (dy === 0 || !root._listShown) return;
        notesList.step(dy);
        if (root.docs) notesList.takeFocus();
        else notesList.focusList();
    }
    function openCursor() {
        if (root._listShown && (root.docs || notesList.listFocused)) notesList.openSelected();
        else root._focusEditor(true);
    }
    // m / the Menu key (the keymap's card menu): the open note's menu in
    // the list — pin, rename, delete from the keyboard.
    function openCursorMenu() {
        if (!root._listShown) return;
        notesList.openCursorMenu();
    }

    // Main offers Mouse4 to the frontmost local layer before history. A
    // regular note or page, even with the caret in it, leaves history live.
    function handleBack() {
        if (!root.visible || root._focusInPopup) return false;
        if (acPopup.visible) { root._hideAutocomplete(); return true; }
        if (findBar.visible) { findBar.close(); return true; }
        if (root._documents && root._documents.find && root._documents.find.visible) { root._documents.find.close(); return true; }
        const blocks = root._shownLive();
        if (blocks && blocks.finding) { blocks.closeFind(); return true; }
        if (root._taskPane || notesList.taskScope) { notesList.taskBack(); return true; }
        if (notesList.filtering) { notesList.setFilter(""); return true; }
        if (root._documents && root._documents.draft && root._documents.draft.visible) { root.leavePage(() => root.takeFocus()); return true; }
        if (root.docs && notesList.links && notesList.addingLink) { notesList.cancelLink(); return true; }
        if (root._narrowDocs && root._listShown && (root.pageId || root._creatingPage || root.shownDocData)) {
            root._showDocList = false;
            root.takeFocus();
            return true;
        }
        return false;
    }

    // Ctrl+F in Notes filters the notes, not the task search in the top bar;
    // with the keyboard in the note's text it finds in the note (dogfood
    // 2026-10-30).
    function focusSearch() {
        if (root._emptyPages) { root.takeFocus(); return; }
        if (root._documents && root._documents.snippet.visible && (root._documents.snippetSource.activeFocus || root._documents.find.hasKeys)) {
            root._documents.find.open();
            return;
        }
        const blocks = root._shownLive();
        // While narrowing a list, a second Find continues that filter.
        if (blocks && (blocks.finding || (!!root._taskPane && blocks.editor.activeFocus) || (!notesList.filter.length
                && (blocks.editor.activeFocus || (root.docs && blocks.documentFocused))))) {
            blocks.openFind();
            return;
        }
        if (root._noteShown && root.viewMode !== "live" && (editor.activeFocus || findBar.hasKeys)) {
            findBar.open();
            return;
        }
        if (root.docs) root._showDocList = true;
        else if (!root._listShown) root._listPref = "shown";
        notesList.focusFilter();
    }

    // ── Scroll sync between the two panes ────────────────────────────
    // Which pane last moved under the reader's hand. The follower's own
    // movement re-enters here, so the leader is held for a moment to stop the
    // two from chasing each other.
    property string _syncOwner: ""
    Timer {
        id: syncRelease
        interval: 150
        onTriggered: root._syncOwner = ""
    }

    function _syncFrom(who) {
        if (root.viewMode !== "split") return;
        if (root._syncOwner !== "" && root._syncOwner !== who) return;
        root._syncOwner = who;
        syncRelease.restart();
        Qt.callLater(root._applySync, who);
    }

    function _syncSearchResult(offset) {
        if (!findBar.visible || findBar.current < 0 || findBar.matches[findBar.current] !== offset) return;
        root._applySync("editor", offset);
    }
    function _applySync(who, matchOffset) {
        if (root.viewMode !== "split" || !root._preview || !previewHost.visible) return;
        if (root._syncOwner && root._syncOwner !== who) return;
        if (who === "editor") {
            // Use the document's block index instead of copying and splitting
            // the entire prefix on every scroll near the end of a long log.
            const found = matchOffset >= 0 && findBar.visible
                && findBar.current >= 0 && findBar.matches[findBar.current] === matchOffset;
            if (!found && findBar.hasKeys && findBar.current >= 0 && !notesScroll.moving) return;
            const line = mdEditor.lineAtPosition(found ? matchOffset
                : editor.positionAt(0, Math.max(0, notesScroll.contentY - editor.y)));
            if (line < 0) return;
            const row = mdDocument.rowForLine(line);
            if (row >= 0) root._preview.positionViewAtIndex(row, found ? ListView.Contain : ListView.Beginning);
        } else {
            const row = root._preview.indexAt(1, root._preview.contentY + 1);
            if (row < 0) return;
            const line = mdDocument.firstLineOfRow(row);
            if (line < 0) return;
            const rect = editor.positionToRectangle(mdDocument.positionForLine(line));
            notesScroll.contentY = Math.max(0, Math.min(rect.y,
                Math.max(0, notesScroll.contentHeight - notesScroll.height)));
        }
    }

    function _fuzzyScore(q, s) {
        if (q.length === 0) return 0;
        const ql = q.toLowerCase();
        const sl = s.toLowerCase();
        let i = 0, j = 0, score = 0, lastPos = -2;
        while (i < ql.length && j < sl.length) {
            if (ql[i] === sl[j]) {
                score += (lastPos + 1 === j ? 10 : 2);
                lastPos = j;
                i++;
            }
            j++;
        }
        if (i < ql.length) return -1;
        score -= lastPos * 0.05;
        // Clamp: a late single-char match must not go negative and be dropped by
        // the caller's `if (sc < 0) continue` as though the char were absent.
        return Math.max(0, score);
    }

    // Ranked already, the way every @-mention box finds people: the id, a
    // login made of the name ("r.losev"), the name's words in either script.
    function _peopleEntries(filter) {
        const hits = AppController.matchPeople(filter, 8);
        const out = [];
        for (let i = 0; i < hits.length; i++) {
            out.push({ kind: "person", id: hits[i].id, label: hits[i].name,
                       sub: hits[i].role || "", color: hits[i].color });
        }
        return out;
    }
    function _linkTaskEntries(filter) {
        const hits = AppController.matchTasks(filter, 4);
        const out = [];
        for (const hit of hits) {
            const key = hit.key && hit.key !== hit.id ? hit.key : "";
            out.push({ kind: "task", id: hit.id, label: hit.title, key: key,
                sub: [key, hit.statusName].filter(s => !!s).join(" · "), color: Theme.accent });
        }
        return out;
    }
    function _taskEntries() {
        if (root._acTasks) return root._acTasks;
        const out = [];
        const m = AppController.tasks;
        const id = m.roleOf("id"), title = m.roleOf("title"), priority = m.roleOf("priority"), key = m.roleOf("externalKey");
        for (let i = 0; i < m.rowCount(); i++) {
            const idx = m.index(i, 0);
            const task = m.data(idx, id);
            const external = m.data(idx, key);
            out.push({
                kind: "task",
                id: task,
                key: external && task !== external ? external : "",
                label: m.data(idx, title),
                sub: [external !== task && external, m.data(idx, priority)].filter(s => !!s).join(" · "),
                color: Theme.accent
            });
        }
        root._acTasks = out;
        return out;
    }

    // [[ offers the notes first — linking another note is what [[ is for now
    // that a profile has many — then this note's own headings. It offered
    // only the headings.
    function _headingEntries() {
        if (!root._acNotes) {
            const notes = [];
            const choices = AppController.noteListRows("");
            const hints = Source.noteHints(choices, AppController.notes);
            for (const n of choices) {
                if (n.id === AppController.activeNoteId) continue;
                notes.push({ kind: "note", id: n.id, label: n.title || "", folder: n.folder || "",
                    sub: hints[n.id] || n.path || n.folder || "", color: Theme.accent });
            }
            root._acNotes = notes;
        }
        if (!root._acHeadings) {
            // A hidden preview can still contain the last team's outline.
            // The live block editor already has its own current document.
            const headings = root.viewMode === "live" ? root._blocks.document.outline.map(h => h.text)
                : mdDocument.ownOutline ? mdDocument.outline.map(h => h.text)
                : editor.length < 200000 ? AppController.noteHeadings(editor.text) : [];
            root._acHeadings = Array.from(new Set(headings), h => ({
                kind: "heading", id: "", label: h, sub: "", color: Theme.accent
            }));
        }
        return root._acNotes.concat(root._acHeadings);
    }

    // A character that can be part of an @name or #tag: letters of any
    // script, digits, and _ . - — the ASCII-only test made Cyrillic names
    // impossible to mention from the editor.
    function _isNameChar(ch) {
        if (!ch) return false;
        if (/[0-9_.\-]/.test(ch)) return true;
        return ch.toLowerCase() !== ch.toUpperCase();
    }

    function _rebuildMatches() {
        if (acTrigger === "@") {
            acMatches = _peopleEntries(acFilter);
            acSelected = 0;
            return;
        }
        // [[ offers tasks too, after the notes: "/ Link to a task" put an
        // empty [[]] with nothing to pick from (PERSONA-21).
        const source = acTrigger === "#"  ? _taskEntries()
                     : acTrigger === "[[" ? _headingEntries().concat(acFilter.trim().length > 0 ? _linkTaskEntries(acFilter) : [])
                     : [];
        const scored = [];
        for (let i = 0; i < source.length; i++) {
            const e = source[i];
            const hay = e.kind === "task" ? [e.id, e.label, e.key || ""].join(" ") : e.label;
            let sc = _fuzzyScore(acFilter, hay);
            // A folder-qualified [[link]] is also a useful way to narrow
            // down a list of runbooks whose titles are all the same.
            if (sc < 0 && e.kind === "note" && (e.folder || e.sub)) {
                sc = _fuzzyScore(acFilter, (e.folder ? e.folder + "/" : "") + e.label + " " + e.sub);
            }
            if (sc < 0) continue;
            let at = scored.length;
            while (at > 0 && scored[at - 1].score < sc) --at;
            if (at >= 8) continue;
            scored.splice(at, 0, { entry: e, score: sc });
            if (scored.length > 8) scored.pop();
            if (!acFilter && scored.length === 8) break;
        }
        acMatches = scored.map(x => x.entry);
        acSelected = 0;
    }

    // ↑ ↓ Enter Tab Esc while the list is up, for whichever field it serves.
    function _acKey(event) {
        if (!acPopup.opened || acMatches.length === 0 || !root._acField || root._acField.inputMethodComposing) return false;
        if ((event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier) return false;
        if (event.key === Qt.Key_Down) {
            root.acSelected = Math.min(root.acMatches.length - 1, root.acSelected + 1);
            return true;
        }
        if (event.key === Qt.Key_Up) {
            root.acSelected = Math.max(0, root.acSelected - 1);
            return true;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Tab) {
            root._commitAutocomplete();
            return true;
        }
        if (event.key === Qt.Key_Escape) {
            root._hideAutocomplete();
            return true;
        }
        return false;
    }

    function _hideAutocomplete() {
        if (!acTrigger && !acMatches.length && !acPopup.visible
                && !root._acTasks && !root._acNotes && !root._acHeadings) return;
        root._acTasks = root._acNotes = root._acHeadings = null;
        acTrigger = "";
        acTriggerPos = -1;
        acFilter = "";
        acMatches = [];
        acPopup.close();
    }

    function _isTriggerContextChar(ch) {
        // Allow @ / # only at word-boundaries (start of text, after whitespace
        // or after common separators).
        if (!ch) return true;
        return /[\s.,;:!?()\[\]{}]/.test(ch);
    }

    function _revealNoteCaret() {
        if (!editor.activeFocus || !notesScroll.visible || root._reloading) return;
        DesktopKeys.revealField(notesScroll, editor, Theme.spSm);
        if (acPopup.visible && root._acField === editor) root._placeAcPopup();
    }

    function _openAcPopup() {
        if (acMatches.length === 0) { acPopup.close(); return; }
        root._placeAcPopup();
        if (!acPopup.opened) acPopup.open();
        // The text may wrap while completing a long name. Resolve placement
        // once more after the editor has measured its last visual line.
        if (root._acField === editor) Qt.callLater(root._revealNoteCaret);
    }

    function _placeAcPopup() {
        const cr = root._acField.cursorRectangle;
        const p = root._acField.mapToItem(root, cr.x, cr.y);
        const edge = Theme.spSm;
        const above = p.y - edge - Theme.spXs;
        const below = root.height - p.y - cr.height - edge - Theme.spXs;
        const down = below >= acPopup.fullHeight || below >= above;
        acPopup.room = Math.max(acPopup.rowHeight + 2 * Theme.spXs, down ? below : above);
        acPopup.x = Math.max(edge, Math.min(p.x, root.width - acPopup.width - edge));
        acPopup.y = down ? p.y + cr.height + Theme.spXs : p.y - acPopup.height - Theme.spXs;
    }

    function _detectAutocomplete(field) {
        root._acField = field || editor;
        if (!root._acField.activeFocus || root._acField.selectionStart !== root._acField.selectionEnd
                || root._acField.inputMethodComposing || root._reloading) { _hideAutocomplete(); return; }
        const pos = root._acField.cursorPosition;
        if (pos <= 0) { _hideAutocomplete(); return; }
        // Only the text just before the caret. Reading `editor.text` here
        // copied the whole note on every keystroke and every caret move.
        const base = Math.max(0, pos - 512);
        const txt = root._acField.getText(base, pos);
        const end = txt.length;

        // [[wiki-link]] trigger (HEAP-79) — filter may contain spaces, so scan
        // to the nearest "[[" on the current line rather than a single word.
        const lineStart = txt.lastIndexOf("\n", end - 1) + 1;
        const before = txt.substring(lineStart, end);
        const openIdx = before.lastIndexOf("[[");
        if (openIdx >= 0 && before.substring(openIdx + 2).indexOf("]]") < 0) {
            // Moving through a finished link is reading, not a request to
            // replace it. Keep completing a freshly inserted [[]] template.
            const tail = root._acField.getText(pos, Math.min(pos + 512, root._acField.length)).split("\n", 1)[0];
            const endLink = tail.indexOf("]]");
            const nextLink = tail.indexOf("[[");
            const filling = endLink === 0 && (before.endsWith("[[")
                || (acTrigger === "[[" && acTriggerPos === base + lineStart + openIdx));
            if (endLink >= 0 && (nextLink < 0 || endLink < nextLink) && !filling) {
                _hideAutocomplete();
                return;
            }
            acTrigger    = "[[";
            acTriggerPos = base + lineStart + openIdx;   // index of the first '['
            acFilter     = before.substring(openIdx + 2);
            _rebuildMatches();
            _openAcPopup();
            return;
        }

        let i = end - 1;
        while (i >= 0 && end - i < 64 && root._isNameChar(txt[i])) i--;
        // "@roman losev": one space inside a person's query, once a word
        // follows it ("@Roman_Losev " as inserted still ends the mention).
        // The list closes again when the two words stop matching anyone.
        if (i > 0 && i < end - 1 && txt[i] === " ") {
            let j = i - 1;
            while (j >= 0 && end - j < 64 && root._isNameChar(txt[j])) j--;
            if (j >= 0 && j < i - 1 && txt[j] === "@") i = j;
        }
        if (i < 0) { _hideAutocomplete(); return; }
        const ch = txt[i];
        if (ch !== "@" && ch !== "#") { _hideAutocomplete(); return; }
        if (i > 0 && !_isTriggerContextChar(txt[i - 1])) {
            _hideAutocomplete();
            return;
        }
        acTrigger    = ch;
        acTriggerPos = base + i;
        acFilter     = txt.substring(i + 1, end);
        _rebuildMatches();
        if (acMatches.length === 0) {
            acPopup.close();
            return;
        }
        _openAcPopup();
    }

    // A note title or heading as it goes between [[ ]]: "#" and "|" would
    // start a heading and a label, so they are escaped, as is a backslash
    // that would escape what follows it. NoteGraph.h escapeLinkName is the
    // same rule; resolveLink reads it back.
    function _escapeLinkName(s) {
        return (s || "").replace(/\\(?=[!-\/:-@\[-`{-~]|$)/g, "\\\\").replace(/[#|]/g, "\\$&");
    }

    // A clipboard link must also work in another folder. Resolve it without
    // the local preference for the current note's neighbours. Never copy a
    // physical Vault path from the display hint.
    function _wikiTarget(id, title, folder, fromNote) {
        const label = root._escapeLinkName(title);
        const readable = label && !/[\[\]\r\n]/.test(label);
        if (readable && AppController.resolveNoteLink(label, fromNote).noteId === id) return label;
        if (readable && folder && !/[\[\]\r\n]/.test(folder)) {
            const qualified = root._escapeLinkName(folder) + "/" + label;
            if (AppController.resolveNoteLink(qualified, fromNote).noteId === id) return qualified;
        }
        return fromNote ? "id:" + id + (readable ? "|" + label : "") : "";
    }

    function _commitAutocomplete() {
        if (acMatches.length === 0 || acSelected < 0 || acSelected >= acMatches.length) {
            _hideAutocomplete();
            return;
        }
        const e = acMatches[acSelected];
        const f = root._acField;
        if (!f || acTriggerPos < 0 || f.getText(acTriggerPos, f.cursorPosition) !== acTrigger + acFilter) {
            _hideAutocomplete();
            return;
        }
        if ((e.kind === "note" && e.id && AppController.notes.indexOfId(e.id) < 0)
                || (e.kind === "task" && AppController.taskById(e.id).id !== e.id)) {
            _hideAutocomplete();
            AppController.showToast(e.kind === "task" ? I18n.t("ws.widget.missingTask").arg(e.id)
                                                      : I18n.t("cmd.missingDocument"));
            return;
        }
        const link = e.kind === "task" ? e.id : e.kind === "note" && e.id
                   ? root._wikiTarget(e.id, e.label, e.folder, true) : root._escapeLinkName(e.label);
        const person = acTrigger === "@" ? AppController.personById(e.id) : null;
        const handle = person && person.id === e.id && person.name === e.label
                     ? Mention.personToken(AppController, e.label, e.id) : "";
        if (acTrigger === "@" && !handle) {
            _hideAutocomplete();
            AppController.showToast(I18n.t("person.staleQuestion"));
            return;
        }
        const insert = (acTrigger === "@")  ? "@" + handle + " "
                     : (acTrigger === "[[") ? "[[" + link + "]] "
                     : "#" + e.id + " ";
        let pos = f.cursorPosition;
        // The "]]" the "/" menu put after the caret is part of the link.
        if (acTrigger === "[[" && f.getText(pos, pos + 2) === "]]") pos += 2;
        // Replace the "@filter" / "#filter" span in place (remove + insert) so
        // the caret stays at the edit point instead of resetting to 0. (HEAP-65)
        Mention.commit(f, acTriggerPos, pos, insert);
        _hideAutocomplete();
    }

    // "/today", "/fri" typed as a word of its own becomes an ISO date. Only
    // as a word of its own: "http://x.com/now" and "src/mon/main.c" are a URL
    // and a path, and rewriting them on Enter mangled both.
    function _expandSlashDate() {
        const pos = editor.cursorPosition;
        const from = Math.max(0, pos - 96);
        const sub = editor.getText(from, pos);
        const lineStart = sub.lastIndexOf("\n") + 1;
        const m = sub.substring(lineStart).match(/(^|[\s(\[{])\/([A-Za-zА-Яа-яЁё]+)$/);
        if (!m) return false;
        const word = m[2];
        const parsed = AppController.parseDateTime(word, new Date());
        if (!parsed || !parsed.ok || !parsed.start) return false;
        const d = parsed.start;
        const iso = d.getFullYear() + "-" +
                    String(d.getMonth() + 1).padStart(2, "0") + "-" +
                    String(d.getDate()).padStart(2, "0");
        const slashPos = pos - (word.length + 1);
        editor.remove(slashPos, pos);
        editor.insert(slashPos, iso);
        return true;
    }

    // Ctrl+Z / Ctrl+Shift+Z when the text field has nothing of its own left to
    // undo: hand the key to the app's undo, which holds note deletes and
    // imports. Returns true when it did.
    function _globalUndoFallback(field, event) {
        if (event.matches(StandardKey.Undo) && !field.canUndo && AppController.hasPendingUndo) {
            AppController.undoPastDocument();
            event.accepted = true;
            return true;
        }
        if (event.matches(StandardKey.Redo) && !field.canRedo && AppController.canRedo) {
            AppController.redo();
            event.accepted = true;
            return true;
        }
        return false;
    }

    // Move the caret to `off` and scroll the editor so it is visible.
    function _jumpToOffset(off, hit, snap) {
        if (off < 0) return;
        if (hit && hit.column >= 0)
            off = DesktopKeys.matchPosition(snap === undefined ? editor.text : snap, off, hit);
        // Live: the block of that line opens, caret at its start. The hidden
        // source field took the focus, and what was typed went in unseen,
        // breaking the heading (KNOW-3).
        if (root.viewMode === "live") {
            root.pageId = "";
            // At the end of the line, past a heading's "## ": at its start the
            // first letter typed broke the heading (KNOW-3).
            if (hit && hit.column >= 0) root._blocks.revealPosition(off, 0);
            else root._blocks.revealHeading(off);
            return;
        }
        if (root.viewMode === "preview") root.viewMode = "split";
        editor.forceActiveFocus();
        editor.cursorPosition = off;
        const cr = editor.positionToRectangle(off);
        const maxY = Math.max(0, notesScroll.contentHeight - notesScroll.height);
        notesScroll.contentY = Math.max(0, Math.min(cr.y - 40, maxY));
        lineArrivalFlash.y = editor.y + cr.y - Theme.sp2xs;
        lineArrivalFlash.height = Math.max(Theme.px(20), cr.height + 2 * Theme.sp2xs);
        lineSpot.trigger();
    }
    function _jumpToHeading(name) {
        _jumpToOffset(AppController.noteHeadingOffset(editor.text, name));
    }
    function _jumpToLine(lineNum, hit) {
        // A search hit only needs a UTF-16 position. In rich and plain
        // editing there is no reason to parse a hidden Markdown preview.
        const text = root._noteSnapshot();
        const drawn = root.viewMode === "live" ? root._blocks.document : previewHost.visible ? mdDocument : null;
        if (drawn && drawn.text === text) {
            _jumpToOffset(drawn.positionForLine(lineNum - 1), hit, text);
            return;
        }
        let off = 0;
        for (let i = 1; i < lineNum; ++i) {
            const end = text.indexOf("\n", off);
            if (end < 0) { off = text.length; break; }
            off = end + 1;
        }
        _jumpToOffset(off, hit, text);
    }

    function copyDocumentLink() {
        const owner = AppController.activeProfileId;
        const page = root.docs && !!root.pageId;
        const id = page ? root.pageId : root._loadedNoteId;
        if (!id || (page ? root._documents.page._loadedId !== id || root._documents.page._loadedOwner !== owner
            : !root._noteShown || root._loadedProfileId !== owner || AppController.activeNoteId !== id)) return;
        const line = page ? root._documents.page.sourceLine() : root.viewMode === "live"
            ? root._blocks.sourceLine() : mdEditor.lineAtPosition(editor.selectionStart);
        root._flushPending();
        if (AppController.activeProfileId !== owner
                || (page ? AppController.docPages.indexOfId(id) : AppController.notes.indexOfId(id)) < 0) return;
        const address = page ? AppController.docPageDeepLink(id, line) : AppController.noteDeepLink(id, line);
        if (!address) return;
        AppController.copyToClipboard(address);
        AppController.showToast(I18n.t("taskdoc.linkCopied"));
    }

    component NoteAction: NoteToolButton { showTip: !findBar.opened }

    Rectangle { anchors.fill: parent; color: Theme.bg }

    DocsHeader {
        id: docsHeader
        visible: root.docs
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        tab: root.docTab
        pageCount: notesList.pages.length
        linkCount: notesList.linkCount
        shortWindow: root._short
        onSelected: kind => root.selectDocTab(kind)
        onNewPage: root.startPage("", false)
        onNewLink: root.startLink()
    }

    RowLayout {
        anchors.fill: parent
        anchors.topMargin: docsHeader.visible ? docsHeader.implicitHeight : 0
        spacing: 0

        // ── The list (DG-070) ─────────────────────────────────────
        // Which notes there are, and which one is open. Runs the full height
        // with its own "Knowledge +" on top (sheet H2-Knowledge); folds away
        // on a narrow window, where the note needs the width more.
        NotesListPane {
            id: notesList
            objectName: "notes-list-pane"
            visible: root._listShown
            workspaceVisible: root.visible
            reader: root._taskPane
            // An ancestor hides the entire workspace on navigation. Keep
            // the list's share so the editor doesn't rewrap every line on
            // leaving Notes and then rewrap it again on return.
            Layout.fillWidth: root.docs && !docColumn.showDocument
            Layout.preferredWidth: !root._listShown ? 0 : root.docs
                ? Math.max(Theme.px(215), Math.min(Theme.px(290), root.width * 0.29))
                                   : notesList.taskScope ? Math.min(Theme.px(312), root.width * 0.39)
                : Math.min(Theme.px(root.width > Theme.px(1440) ? 300 : root.width > Theme.px(1120) ? 280 : 248), root.width * 0.35)
            Layout.fillHeight: true
            mode: root.mode
            docTab: root.docTab
            onCreatePageRequested: parentId => root.startPage(parentId, false)
            onEditPageRequested: id => root.startPage("", true, id)
            openPageId: root._creatingPage && root._documents ? root._documents.draft.pageId : root.pageId
            shownKey: root.shownKey
            stepHints: root._altHeld && root._keysOn && !root.docs
            onNoteActivated: (id) => {
                // Flush first: the editor debounces its saves, so the last
                // keystrokes are still only in the text field here and
                // switching would drop them.
                root._flushPending();
                root.pageId = "";
                root.shownDoc = null;
                AppController.activeNoteId = id;
            }
            onTaskNoteSelected: (hit, edit) => {
                root._flushPending();
                findBar.dismiss();
                root._hideAutocomplete();
                taskReader.active = true;
                if (root._taskPane) root._taskPane.show(hit, edit);
            }
            onTaskCursorChanged: if (!notesList.taskCursor) taskReader.active = false
            onTaskListRequested: if (!root._listShown) root._listPref = "shown"
            onTaskNoteRequested: hit => {
                root._flushPending();
                root.taskNoteRequested(hit);
            }
            // "+" makes a note to write in: the cursor goes there.
            onNewNoteRequested: root.newNoteAndEdit()
            // Return on the list (IDIOT-KNOW-8); Esc on an empty filter goes
            // back to the note drawn (IDIOT-KNOW-7, A4-6).
            onEditRequested: root._focusEditor(true)
            onCopyNoteLinkRequested: (id, title, folder) => {
                if (!id || AppController.notes.indexOfId(id) < 0) return;
                const target = root._wikiTarget(id, title, folder, false);
                AppController.copyToClipboard(target ? "[[" + target + "]]" : AppController.noteDeepLink(id));
                AppController.showToast(I18n.t("md.link.copied"));
            }
            onNoteMatchActivated: (id, offset) => {
                if (id !== AppController.activeNoteId || !root._noteShown || offset < 0) return;
                // Search offsets refer to the original Vault file. TextEdit
                // represents each CRLF as a single character.
                const raw = root._loadedBody;
                const pos = raw.length === root._loadedText.length ? offset
                          : raw.slice(0, offset).replace(/\r\n/g, "\n").length;
                root._jumpToOffset(Math.min(pos, editor.length), {column: 0});
            }
            onDocumentRequested: root.takeFocus()
            onImportRequested: root.importRequested()
            onTableImportRequested: (what) => root.importTable(what)
            // A page or a snippet opens here in the document, a reference
            // under the link rules; a contact's handle is copied.
            onRefActivated: (url) => root._openExternal(url)
            onPageActivated: (id) => root.openPage(id)
            onItemShown: r => root.showDoc(r)
            onSnippetSaved: (previousKey, itemId) => {
                if (!root.shownDoc || root.shownDoc.catalogKey !== previousKey) return;
                const current = notesList.catalog.find(r => r.kind === "snippet" && r.itemId === itemId);
                if (current) root.shownDoc = notesList.snapshotSnippet(current, previousKey);
            }
            onContactActivated: (handle) => {
                AppController.copyToClipboard(handle);
                AppController.showToast(I18n.t("docs.toast.copied").arg(handle));
            }
        }

        Loader {
            id: taskReader
            active: false
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            sourceComponent: TaskNotePane {
                list: notesList
                buffer.textColumn: Theme.px(root.textWidthPref)
                buffer.wideColumn: Theme.px(root.codeWidthPref)
                onLinkActivated: (kind, target) => root._followLink(kind, target)
                onShowList: {
                    if (!root._listShown) root._listPref = "shown";
                    notesList.focusList();
                }
            }
        }

        Item {
            visible: notesList.taskScope && !root._taskPane
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            EmptyState {
                objectName: "task-notes-no-results"
                visible: !notesList.taskSearchBusy
                width: parent.width
                anchors.centerIn: parent
                readonly property bool searching: !!notesList.filter.trim()
                glyph: searching ? "search" : "pen"
                title: I18n.t(searching ? "notes.noMatches" : "notes.noTaskNotes")
                line: I18n.t(searching ? "notes.noMatches.hint" : "notes.allNotes")
                lineButton: true
                onLineActivated: {
                    if (!root._listShown) root._listPref = "shown";
                    if (!searching) { notesList.leaveTaskNotes(); return; }
                    notesList.setFilter("");
                    notesList.focusFilter();
                }
            }
        }

        // ── The document (DG-071) ─────────────────────────────────
        ColumnLayout {
            id: docColumn
            objectName: "notes-document"
            readonly property bool showDocument: !notesList.taskScope && !root._taskPane
                && (!root.docs || (!notesList.fullList && !(root._narrowDocs && root._listShown)))
            visible: showDocument
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // What this is and how fresh, above the title — plus quiet contextual
            // note actions (Scratchpad, Action items -> tasks, Copy deep link).
            RowLayout {
                visible: !root.docs || (root._narrowDocs && !root._emptyPages) || (root.pageId.length > 0 && !root._creatingPage)
                Layout.fillWidth: true
                Layout.leftMargin: root._docInset + root._mdSide
                Layout.rightMargin: root._docInset
                Layout.topMargin: root._tightDocument ? Theme.spSm : root.docs ? Theme.spLg : Theme.px(18)
                Layout.bottomMargin: root._tightDocument ? Theme.spXs : Theme.spSm
                spacing: root._tightDocument ? Theme.spXs : Theme.spSm
                Text {
                    id: trail
                    objectName: "docs-crumb"
                    readonly property var path: root.docs ? notesList.ancestors(root.pageId) : []
                    readonly property var up: path.length ? path[path.length - 1] : null
                    visible: root.docs
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    textFormat: Text.PlainText
                    text: {
                        if (root._narrowDocs) return "‹ " + I18n.t(root.docTab === "snippet" ? "knowledge.snippets" : "docs.allPages");
                        const names = trail.path.map(p => p.name);
                        return [I18n.t("knowledge.pages")].concat(names).join("  ›  ");
                    }
                    color: backToList.hovered ? Theme.accentStrong : Theme.textMuted
                    font.underline: backToList.hovered
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    elide: Text.ElideMiddle
                    ClickArea {
                        id: backToList
                        objectName: "docs-crumb-open"
                        enabled: root._narrowDocs || !!trail.up
                        role: Accessible.Link
                        label: !root._narrowDocs && trail.up ? I18n.t("docs.openParent").arg(trail.up.name)
                            : I18n.t(root.docTab === "snippet" ? "knowledge.snippets" : "docs.allPages")
                        onActivated: {
                            if (!root._narrowDocs && trail.up) root.openPage(trail.up.id);
                            else { root._showDocList = true; notesList.focusList(); }
                        }
                    }
                }
                NoteAction {
                    objectName: "docs-page-link"
                    visible: root.docs && !!root.pageId && !root._creatingPage
                    glyph: "link"
                    label: I18n.t("taskdoc.copyLink")
                    onActivated: root.copyDocumentLink()
                }
                PillButton {
                    objectName: "docs-page-edit"
                    visible: root.docs && !!root.pageId && !root._creatingPage
                    text: I18n.t(root._tightDocument ? "knowledge.edit" : "docs.editPage")
                    onClicked: root.startPage("", true)
                }
                Item {
                    id: noteMetaSlot
                    visible: !root.docs
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: findBar.visible ? findBar.implicitHeight : noteMeta.implicitHeight
                    Text {
                        id: noteMeta
                        objectName: "notes-meta"
                        visible: !findBar.visible
                        anchors.fill: parent
                        textFormat: Text.PlainText
                        text: root._metaLine
                        font.family: Theme.fontUi
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideRight
                    }
                }
                PillButton {
                    objectName: "notes-vault-source"
                    visible: root._noteShown && !!root._sourceFile.path && !(root._tightDocument && findBar.opened)
                    text: I18n.t(["conflict", "missing", "review", "unreadable"].includes(root._sourceFile.status)
                        ? "notes.file.review" : root._sourceFile.watching ? "notes.file.connected" : "notes.file.title")
                    actionHint: root._sourceFile.path || ""
                    onClicked: {
                        if (!root._sourceDialog) root._sourceDialog = root._sourceFactory.createObject(root);
                        root._sourceDialog.openFor(AppController.activeNoteId);
                    }
                }
                NoteAction {
                    objectName: "notes-list-show"
                    visible: root._noteShown && !root._listShown && !(root._tightDocument && findBar.opened)
                    glyph: "list"
                    label: I18n.t("notes.showList")
                    shortcutId: "notes.toggleList"
                    onActivated: { root.toggleList(); notesList.focusList(); }
                }
                NoteAction {
                    objectName: "notes-new-here"
                    visible: root._noteShown && !root._listShown && !(root._tightDocument && findBar.opened)
                    glyph: "plus"
                    label: I18n.t("notes.newNote")
                    shortcutId: "notes.new"
                    onActivated: root.newNoteAndEdit()
                }
                NoteAction {
                    objectName: "notes-find-here"
                    visible: root._findOn && !findBar.opened && !!editor.length
                        && (docColumn.width >= Theme.px(412) || !root._sourceFile.path)
                    glyph: "search"
                    label: I18n.t("notes.find.placeholder")
                    shortcutId: "search.focus"
                    onActivated: findBar.open()
                }
                NoteAction {
                    id: noteMore
                    objectName: "notes-actions"
                    visible: root._noteShown && !(root._tightDocument && findBar.opened)
                    glyph: "more"
                    label: I18n.t("notes.actions")
                    onActivated: noteMenu.popup(noteMore, 0, noteMore.height)
                    AppMenu {
                        id: noteMenu
                        objectName: "notes-actions-menu"
                        readonly property string documentKey: JSON.stringify([root._loadedProfileId, root._loadedNoteId])
                        onDocumentKeyChanged: if (visible) close()
                        AppMenuItem {
                            objectName: "notes-action-link"
                            enabled: !!AppController.activeNoteId
                            text: I18n.t("taskdoc.copyLink")
                            onTriggered: root.copyDocumentLink()
                        }
                        AppMenuItem {
                            objectName: "notes-action-extract"
                            enabled: !!AppController.activeNoteId
                            text: I18n.t("notes.extractTasks")
                            onTriggered: {
                                root._flushPending();
                                const n = AppController.extractNoteActionItems(AppController.activeNoteId);
                                AppController.showToast(n > 0 ? I18n.t("notes.extractedTasks").arg(n) : I18n.t("notes.noActionItems"));
                            }
                        }
                        AppMenuItem {
                            objectName: "notes-action-scratchpad"
                            text: I18n.t("notes.scratchpad")
                            onTriggered: {
                                root._flushPending();
                                const id = AppController.scratchpadNoteId();
                                if (id.length) root._openNoteFromKeys(id);
                            }
                        }
                        AppMenuSeparator {}
                        AppMenuItem {
                            objectName: "notes-list-toggle"
                            text: I18n.t(root._listShown ? "notes.hideList" : "notes.showList")
                            shortcutId: "notes.toggleList"
                            onTriggered: root.toggleList()
                        }
                        AppMenuHeader { text: I18n.t("notes.markdown") }
                        AppMenuItem {
                            objectName: "notes-mode-rich"
                            text: I18n.t("notes.mode.rich")
                            marked: root.viewMode === "rich"
                            onTriggered: root._switchNoteMode("rich")
                        }
                        AppMenuItem {
                            objectName: "notes-mode-split"
                            text: I18n.t("notes.mode.sideBySide")
                            marked: root.viewMode === "split"
                            onTriggered: root._switchNoteMode("split")
                        }
                        AppMenuItem {
                            objectName: "notes-mode-edit"
                            text: I18n.t("notes.mode.source")
                            marked: root.viewMode === "edit"
                            onTriggered: root._switchNoteMode("edit")
                        }
                    }
                }
            }
            Text {
                id: meetingLink
                objectName: "notes-meeting-link"
                visible: !!root._linkedMeeting.id
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                Layout.leftMargin: root._docInset + root._mdSide
                Layout.rightMargin: root._docInset
                Layout.bottomMargin: Theme.sp2xl
                textFormat: Text.PlainText
                text: {
                    const item = root._linkedMeeting;
                    if (!item.id) return "";
                    const when = I18n.fmtDate(item.date, "dayMonthYear")
                        + (item.allDay ? "" : " " + AppController.eventHourLabel(item.start));
                    return I18n.t("notes.openMeeting") + " · " + when + " · " + item.title;
                }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: meetingAction.hovered || meetingAction.keyboardFocused
                color: Theme.accent
                elide: Text.ElideRight
                ClickArea {
                    id: meetingAction
                    objectName: "notes-action-meeting"
                    label: meetingLink.text
                    onActivated: root._openLinkedMeeting()
                }
            }
            // ── The note's files ──────────────────────────────────────
            Flickable {
                id: attachmentsViewport
                objectName: "notes-attachments"
                visible: root._noteAttachments.length > 0 && root._noteShown
                Layout.fillWidth: true
                Layout.leftMargin: root._docInset + root._mdSide
                Layout.rightMargin: root._docInset
                Layout.bottomMargin: Theme.spXs
                Layout.preferredHeight: Math.min(contentHeight,
                    Math.max(Theme.px(36), Math.min(Theme.px(84), docColumn.height * 0.18)))
                Layout.minimumHeight: 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: noteChips.implicitHeight
                ScrollBar.vertical: ThinScrollBar { cue: true }
                onVisibleChanged: if (!visible) contentY = 0
                AttachmentChips {
                    id: noteChips
                    objectName: "notes-attachment-chips"
                    width: Math.max(1, attachmentsViewport.width - Theme.spMd)
                    model: root._noteAttachments
                    onRemoveRequested: (attachmentId) => root.removeAttachmentRefs(attachmentId)
                    onChipFocused: target => DesktopKeys.revealField(attachmentsViewport, target, Theme.spXs)
                }
                Connections {
                    target: AppController
                    function onActiveNoteChanged() { attachmentsViewport.contentY = 0; }
                }
            }

            // ── Editor + preview body ─────────────────────────────────
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: root._docInset
                spacing: 0


                // Editor pane — visible in edit + split modes.
                Flickable {
                    id: notesScroll
                    objectName: "note-source-scroll"
                    visible: (root.viewMode === "rich" || root.viewMode === "edit" || root.viewMode === "split") && root._noteShown
                    // Halves of equal weight in split: one fill alone took
                    // the whole row and left the other at zero.
                    Layout.preferredWidth: 1
                    // Scroll sync: the editor leads while the reader scrolls it.
                    onContentYChanged: if (root.viewMode === "split") root._syncFrom("editor")
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: width
                    contentHeight: editor.implicitHeight + 48 + sourceLinks.height
                    flickableDirection: Flickable.VerticalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ThinScrollBar {
                        objectName: "notes-scrollbar"
                        cue: true
                    }

                    // The wheel is ScrollFeel's, as in every view (it moved
                    // 3x the notch here, dogfood 2026-10-20).

                    // Rich (live preview): what is drawn over the hidden source -
                    // the code box under the text, bullets, boxes, bars, rules
                    // and tables over it - and the source colours in split/edit.
                    MdLivePreview {
                        id: livePreview
                        editor: editor
                        controller: mdEditor
                        documentKey: JSON.stringify([root._loadedProfileId, root._loadedNoteId])
                        flickable: notesScroll
                        rich: root.viewMode === "rich"
                        // The note's text at 1.7, as the drawn note (a-02, R3-083).
                        leading: 1.7
                        // The text column and the code column (dogfood 2026-10-19).
                        proseRight: root._cols.editor - root._cols.text
                        wideRight: root._cols.editor - root._cols.code
                        // Find in the note: a table's cells tint their matches
                        // (the bar's tints are under the grid there).
                        findMatches: findBar.visible ? findBar.matches : []
                        findQuery: findBar.visible ? findBar.query : ""
                        findCaseSensitive: findBar.caseSensitive
                        findCurrent: findBar.current
                        onInternalLinkActivated: (kind, target) => root._followLink(kind, target)
                    }

                    TextArea {
                        id: editor
                        ContextMenu.menu: TextEditMenu {
                            id: noteTextMenu
                            editor: editor
                            markdown: livePreview
                            markdownDocument: root._loadedNoteId
                            fromNote: true
                            taskLink: true
                            interceptPaste: true
                            onPasteRequested: {
                                if (!root.pasteAttachment() && !root.pasteBlock()) editor.paste();
                            }
                            onAboutToShow: {
                                root._hideAutocomplete();
                                noteTextMenu.inTable = root.caretInTable();
                                noteTextMenu.attachmentId = DesktopKeys.attachmentAt(editor);
                                noteTextMenu.canReport = !root.docs && !root.pageId && AppController.devTools.errorMemory !== false;
                                noteTextMenu.canShareReport = noteTextMenu.canReport && editor.text.includes("\n#postmortem #error-memory");
                            }
                            onReportRequested: {
                                const start = editor.selectionStart;
                                const selection = editor.text.slice(start, editor.selectionEnd);
                                if (!selection.trim()) return;
                                root._flushPending();
                                if (!AppController.savePostMortemNote("", selection, "", "", AppController.activeNoteId, start))
                                    AppController.showToast(I18n.t("notes.incident.stale"));
                            }
                            onPreviewReportRequested: {
                                const preview = AppController.incidentPreview(editor.text);
                                if (!preview) {
                                    AppController.showToast(I18n.t("notes.incident.empty"));
                                    return;
                                }
                                if (!root._incidentShare) root._incidentShare = root._incidentFactory.createObject(root);
                                root._incidentShare.preview = preview;
                                root._incidentShare.open();
                            }
                            onTableAction: (op) => root.tableOp(op)
                        }
                        objectName: "notesEditor"
                        x: 24; y: 16
                        // As wide as the wider of the text column and the code
                        // column, in every mode; prose stops at its own edge
                        // (the highlighter's block margins).
                        width: root._cols.editor
                        // Always fill at least the visible viewport so the user can
                        // click anywhere on the canvas to start typing; grow with
                        // content otherwise.
                        height: Math.max(notesScroll.height - 32, implicitHeight + 16)
                        wrapMode: TextArea.Wrap
                        selectByMouse: true
                        placeholderText: I18n.t("notes.placeholderBody")
                        placeholderTextColor: Theme.textDim
                        color: Theme.text
                        cursorDelegate: TextCaret { field: editor }
                        // Starter templates & quick-return pill when opening Notes on a fresh empty draft.
                        Flow {
                            id: notesStarterBar
                            objectName: "notes-starter-bar"
                            visible: root._blankDraft && root.viewMode === "rich"
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.topMargin: Theme.px(50)
                            anchors.leftMargin: Theme.spXs
                            spacing: Theme.spSm
                            readonly property var _lastNonFresh: {
                                if (!notesStarterBar.visible) return null;
                                const list = AppController.recentNotes(6);
                                for (let i = 0; i < list.length; i++) {
                                    if (!list[i].fresh && list[i].id !== AppController.activeNoteId)
                                        return list[i];
                                }
                                return null;
                            }
                            Text {
                                height: Theme.px(30)
                                verticalAlignment: Text.AlignVCenter
                                textFormat: Text.PlainText
                                text: I18n.t("notes.tpl.label")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            Repeater {
                                model: [
                                    { id: "meeting", label: I18n.t("notes.tpl.meeting"), body: I18n.t("notes.tpl.meetingBody").arg(I18n.fmtDate(new Date(), "weekdayDay")) },
                                    { id: "bug", label: I18n.t("notes.tpl.bug"), body: I18n.t("notes.tpl.bugBody") },
                                    { id: "rfc", label: I18n.t("notes.tpl.rfc"), body: I18n.t("notes.tpl.rfcBody") },
                                    { id: "daily", label: I18n.t("notes.tpl.daily"), body: "" }
                                ]
                                delegate: Rectangle {
                                    id: tplBtn
                                    required property var modelData
                                    objectName: "notes-tpl-" + tplBtn.modelData.id
                                    implicitWidth: Math.min(notesStarterBar.width, tplT.implicitWidth + 2 * Theme.spLg)
                                    implicitHeight: Theme.px(30)
                                    radius: Theme.radiusMd
                                    color: tplCA.hovered ? Theme.surfaceCardHover : (Style.fills ? Theme.panel2 : "transparent")
                                    border.width: 1
                                    border.color: tplCA.hovered ? Theme.borderStrong : Theme.border
                                    Text {
                                        id: tplT
                                        anchors.centerIn: parent
                                        width: Math.max(0, tplBtn.width - 2 * Theme.spLg)
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                        text: tplBtn.modelData.label
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    ClickArea {
                                        id: tplCA
                                        label: tplBtn.modelData.label
                                        onActivated: {
                                            if (tplBtn.modelData.id === "daily") {
                                                const dId = AppController.openDailyNote();
                                                if (dId) AppController.activeNoteId = dId;
                                            } else {
                                                if (!root._blankDraft) return;
                                                // Insert as a single native edit so Undo restores
                                                // the empty note. Start in the first writing slot.
                                                const body = tplBtn.modelData.body;
                                                editor.insert(0, body);
                                                editor.forceActiveFocus();
                                                const first = body.indexOf("\n- ");
                                                editor.cursorPosition = tplBtn.modelData.id === "rfc"
                                                    ? body.indexOf("\n") : first < 0 ? editor.length : first + 3;
                                            }
                                        }
                                    }
                                }
                            }
                            Rectangle {
                                visible: !!notesStarterBar._lastNonFresh
                                implicitWidth: Math.min(notesStarterBar.width, Math.min(contT.implicitWidth, Theme.px(260)) + 2 * Theme.spLg)
                                implicitHeight: Theme.px(30)
                                radius: Theme.radiusMd
                                color: contCA.hovered ? Theme.accentSoft : "transparent"
                                border.width: 1
                                border.color: Theme.withAlpha(Theme.accent, 0.45)
                                Text {
                                    id: contT
                                    anchors.centerIn: parent
                                    width: Math.max(0, parent.width - 2 * Theme.spLg)
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: notesStarterBar._lastNonFresh ? I18n.t("notes.continueLast").arg(notesStarterBar._lastNonFresh.title) : ""
                                    color: Theme.accentStrong
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                                ClickArea {
                                    id: contCA
                                    label: contT.text
                                    onActivated: {
                                        if (notesStarterBar._lastNonFresh) {
                                            AppController.activeNoteId = notesStarterBar._lastNonFresh.id;
                                            Qt.callLater(() => editor.forceActiveFocus());
                                        }
                                    }
                                }
                            }
                        }
                        // The note's own face in rich, where it reads as drawn;
                        // the source in mono in split and edit.
                        font.family: root.viewMode === "rich" ? Theme.fontUi : Theme.fontMono
                        font.pixelSize: root.viewMode === "rich" ? Theme.fsLg : Theme.fsMd
                        background: Item {}
                        onTextChanged: {
                            if (root.viewMode === "live" && root._blocks)
                                root._blocks.text = editor.text;
                            if (root._reloading) return;
                            root._scheduleSave();
                            if (editor.activeFocus) {
                                root._noteActivity();
                                root._detectAutocomplete();
                            }
                            referencesTimer.restart();
                            linksTimer.restart();
                        }
                        onCursorPositionChanged: if (editor.activeFocus && !root._reloading) {
                            root._noteActivity();
                            Qt.callLater(root._revealNoteCaret);
                            root._detectAutocomplete();
                        }
                        property bool hasLocation: false
                        onActiveFocusChanged: {
                            if (editor.activeFocus) editor.hasLocation = true;
                            else if (root._acField === editor) root._hideAutocomplete();
                        }
                        Keys.priority: Keys.BeforeItem

                        // Qt delivers shortcut events before key presses, so a
                        // global Ctrl+K would open the command palette and this
                        // field would never see the key. Claiming these while the
                        // editor has focus is what makes them editor-scoped: they
                        // still mean what they always did everywhere else.
                        Keys.onShortcutOverride: (event) => {
                            if (!editor.inputMethodComposing && mdEditor.claimsShortcut(event.key, event.modifiers)) event.accepted = true;
                        }

                        Keys.onPressed: (event) => {
                            if (editor.inputMethodComposing) return;
                            // Autocomplete navigation (when popup is open) takes
                            // priority over markdown continuation.
                            if (root._acKey(event)) { event.accepted = true; return; }
                            if (DesktopKeys.pageByKey(notesScroll, event, editor) || DesktopKeys.atEdge(editor, event)) return;

                            // Tab indents here, so it cannot also be the way out
                            // (SHELL-18). Esc steps out to the list of notes;
                            // Ctrl+Tab / Ctrl+Shift+Tab and F6 / Shift+F6 move on
                            // along the focus chain, as in any editor that keeps
                            // Tab for itself.
                            if (root._leaveEditorKey(editor, event.key, event.modifiers)) {
                                event.accepted = true;
                                return;
                            }

                            // "/" on an empty line: the insert menu, as in the
                            // task document (a-03). Anywhere else "/" is
                            // typed, so "/завтра" still expands to a date.
                            // In an empty table cell, or on the line under a
                            // table, it also has the table's rows and columns.
                            if (root.viewMode === "rich" && event.text === "/" && (root._caretOnEmptyLine() || root._caretInEmptyCell())) {
                                if (!root._insertMenu) root._insertMenu = root._insertFactory.createObject(root);
                                root._insertMenu.tableAt = mdEditor.tableAnchor(editor.cursorPosition);
                                root._insertMenu.openAtCaret();
                                event.accepted = true;
                                return;
                            }

                            // Ctrl+A in rich takes the note's text, not its title
                            // (the "# " heading on the first line); pressed again
                            // over that, everything.
                            if (root.viewMode === "rich" && event.matches(StandardKey.SelectAll)) {
                                const r = root._bodyRange();
                                if (r.start > 0 && !(editor.selectionStart === r.start && editor.selectionEnd === r.end)) {
                                    editor.select(r.start, r.end);
                                    event.accepted = true;
                                    return;
                                }
                            }

                            // A file or a picture on the clipboard is attached
                            // and linked; a table becomes a pipe table; anything
                            // else pastes as text, as Ctrl+Shift+V always does.
                            // Right after a picture pasted with text beside it,
                            // Ctrl+Shift+V puts the text in its place.
                            if (event.key === Qt.Key_V && (event.modifiers & ~Qt.KeypadModifier) === (Qt.ControlModifier | Qt.ShiftModifier)) {
                                root.pasteAsText();
                                event.accepted = true;
                                return;
                            }
                            if (event.matches(StandardKey.Paste) && (root.pasteAttachment() || root.pasteBlock())) {
                                event.accepted = true;
                                return;
                            }

                            // Ctrl+Z with nothing left to undo in the text means the
                            // last thing done to the notes themselves — a delete, an
                            // import. The field is always focused here, so without
                            // this the app-wide undo was unreachable from Notes.
                            if (livePreview.historyKey(event) || root._globalUndoFallback(editor, event)) return;

                            // Slash-commands — /today, /tomorrow, /завтра, etc.
                            // Tab or Enter replaces "/<word>" with a parsed ISO
                            // date when the chrono parser recognises the word.
                            if (event.key === Qt.Key_Tab
                                || event.key === Qt.Key_Return
                                || event.key === Qt.Key_Enter)
                            {
                                if (root._expandSlashDate() && event.key === Qt.Key_Tab) {
                                    event.accepted = true;
                                    return;
                                }
                                // Enter still ends the line after expanding: the
                                // reader pressed it to get a new one.
                            }

                            // Everything below is markdown editing, which lives
                            // in C++ so it can be tested without driving the UI,
                            // and is shared with the doc page editor. See
                            // MdEditOps: each operation is one undo step.
                            mdEditor.setSelection(editor.selectionStart, editor.selectionEnd);
                            if (mdEditor.handleKey(event.key, event.modifiers) || mdEditor.typeText(event.text)) event.accepted = true;
                        }
                        // A right-click puts the caret where it was made (with
                        // nothing selected), so the menu's table rows are about
                        // the table under the pointer.
                        PointHandler {
                            acceptedButtons: Qt.RightButton
                            onActiveChanged: {
                                if (active && editor.selectionStart === editor.selectionEnd)
                                    editor.cursorPosition = editor.positionAt(point.position.x, point.position.y);
                            }
                        }
                    }

                    // Brief horizontal highlight when jumping to a line/heading/search hit.
                    Item {
                        id: lineArrivalFlash
                        objectName: "notes-line-arrival"
                        z: editor.z + 2
                        x: editor.x - Theme.spSm
                        width: editor.width + 2 * Theme.spSm
                        height: Theme.px(24)
                        SpotlightPulse {
                            id: lineSpot
                            radius: Theme.radiusSm
                            showBar: true
                        }
                    }

                    // Top scroll-edge hairline stuck to the visible top of the viewport.
                    Rectangle {
                        z: 10
                        x: 0
                        y: notesScroll.contentY
                        width: notesScroll.width
                        height: 1
                        visible: notesScroll.contentY > 2
                        color: Theme.border
                    }

                    // The block editor already has a tail. Other modes need
                    // the very same task and link actions on narrow screens.
                    Loader {
                        id: sourceLinks
                        x: editor.x
                        y: editor.implicitHeight + 32
                        width: editor.width
                        height: item ? (item as Item).implicitHeight : 0
                        active: notesScroll.visible && !root.showBacklinks && root._hasLinks
                        visible: active
                        sourceComponent: inlineLinks
                        Keys.onEscapePressed: root.takeFocus()
                    }
                    // The draggable text and code edges stay in the viewport.
                    NoteColumnEdge {
                        id: codeEdge
                        objectName: "notes-code-edge"
                        viewport: notesScroll
                        originX: editor.x
                        // One line when the two columns end together.
                        visible: root.codeEdgeOn && root._noteShown && root.viewMode !== "live" && Math.abs(root._cols.code - root._cols.text) >= 2
                        edgeX: editor.x + root._cols.code
                        label: I18n.t("notes.edge.code")
                        prefWidth: root.codeWidthPref
                        onDragTo: (v) => root._dragCode = v
                        onDragDone: (v) => { root.writeNotesPref("codeWidth", v); root._dragCode = -1; }
                        onResetRequested: { root.writeNotesPref("codeWidth", undefined); root._dragCode = -1; }
                        dim: true
                    }
                    NoteColumnEdge {
                        id: textEdge
                        objectName: "notes-text-edge"
                        viewport: notesScroll
                        originX: editor.x
                        visible: root.textEdgeOn && root._noteShown && root.viewMode !== "live"
                        edgeX: editor.x + root._cols.text
                        label: I18n.t("notes.edge.text")
                        prefWidth: root.textWidthPref
                        onDragTo: (v) => root._dragText = v
                        onDragDone: (v) => { root.writeNotesPref("textWidth", v); root._dragText = -1; }
                        onResetRequested: { root.writeNotesPref("textWidth", undefined); root._dragText = -1; }
                    }
                }
                // Vertical divider — only in split mode.
                Rectangle {
                    visible: root.viewMode === "split" && root._noteShown
                    Layout.preferredWidth: 1
                    Layout.maximumWidth: 1
                    Layout.fillHeight: true
                    color: Theme.border
                }

                // Preview pane — visible in preview + split modes.
                //
                // Draws the parsed document row by row. It replaces a read-only
                // TextArea with textFormat: MarkdownText, which handed the whole
                // note to Qt and gave nothing back — no say in how an element
                // looked, and no way to ask which lines produced it.
                Loader {
                    id: previewHost
                    active: false
                    visible: root.viewMode === "split" && root._noteShown
                    Layout.preferredWidth: 1
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: MdView {
                        id: preview
                        objectName: "notesPreview"
                        // When switching to split, the model can arrive before the first
                        // layout. A zero-sized ListView ignores positionViewAtIndex().
                        readonly property bool canRevealMatch: visible && width > 0 && height > 0 && count > 0
                        onCanRevealMatchChanged: {
                            if (canRevealMatch && findBar.visible && findBar.current >= 0)
                                root._queueSearchSync(findBar.matches[findBar.current]);
                        }
                        fromNote: true
                        linkDocument: root._loadedNoteId
                        // The drawn note beside the source (split). Text in it can
                        // be selected and copied; a double-click puts the caret on
                        // the source line it came from.
                        onVisibleChanged: if (visible && mdDocument.text !== editor.text) mdDocument.text = editor.text
                        document: mdDocument
                        scrollCue: true
                        editorDocument: editor.textDocument
                        // The same columns as the source beside it.
                        textColumn: Theme.px(root._dragText >= 0 ? root._dragText : root.textWidthPref)
                        wideColumn: Theme.px(root._dragCode >= 0 ? root._dragCode : root.codeWidthPref)

                        // The checkbox write already went through the editor's own
                        // document; this only keeps the caret where it was.
                        onTaskToggled: {
                            const caret = editor.cursorPosition;
                            editor.cursorPosition = caret;
                        }

                        // Clicking a rendered block puts the caret on the line that
                        // produced it, and shows the editor if it was hidden.
                        onSourceRequested: (line) => {
                            if (root.viewMode === "preview") root.viewMode = "split";
                            editor.forceActiveFocus();
                            editor.cursorPosition = mdDocument.positionForLine(line);
                        }

                        onInternalLinkActivated: (kind, target) => root._followLink(kind, target)

                        Text {
                            anchors.centerIn: parent
                            visible: preview.count === 0
                            textFormat: Text.PlainText
                            text: I18n.t("notes.preview.empty")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }

                        // ── Scroll sync (split mode) ──────────────────────────
                        // Both panes show the same document, so they should show the
                        // same part of it. Whichever pane the reader is scrolling
                        // leads; the other follows and its own movement is ignored
                        // for a moment, or the two would push each other.
                        onContentYChanged: if (root.viewMode === "split") root._syncFrom("preview")
                    }
                }

                // The note drawn, the block under the caret edited in place.
                Loader {
                    id: liveHost
                    active: false
                    visible: root.viewMode === "live" && root._noteShown
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: MdBlockEditor {
                        id: blocks
                        objectName: "notes-live"
                        placeholder: I18n.t("notes.placeholderBody")
                        wikiTargets: root.viewMode === "live" ? root._wiki : ({})
                        headingRules: false
                        noteType: true
                        fromNote: root._noteShown
                        textColumn: Theme.px(root.textWidthPref)
                        wideColumn: Theme.px(root.codeWidthPref)
                        typeToEdit: true
                        attachOnPaste: true
                        // No room beside the note: its links under the text.
                        tail: blocks.visible && !root.showBacklinks && root._hasLinks ? inlineLinks : null
                        onBlockKey: (event) => { if (root._acKey(event)) event.accepted = true; }
                        onEdited: t => {
                            if (!root._reloading && root._loadedNoteId === AppController.activeNoteId
                                    && root._loadedProfileId === AppController.activeProfileId)
                                root._replaceSource(t, false);
                        }
                        onInternalLinkActivated: (kind, target) => root._followLink(kind, target)
                        onEscaped: if (root._listShown) notesList.focusList()
                        // @ # [[ in the open block (KNOW-8).
                        Connections {
                            target: blocks.editor
                            function onTextChanged() {
                                if (blocks.editor.activeFocus) {
                                    root._noteActivity();
                                    root._detectAutocomplete(blocks.editor);
                                }
                            }
                            function onCursorPositionChanged() {
                                if (blocks.editor.activeFocus) {
                                    root._noteActivity();
                                    root._detectAutocomplete(blocks.editor);
                                }
                            }
                            function onActiveFocusChanged() { if (!blocks.editor.activeFocus && root._acField === blocks.editor) root._hideAutocomplete() }
                        }
                    }
                }


                Loader {
                    id: docsHost
                    active: false
                    visible: root.docs || root.pageId.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: RowLayout {
                        id: documents
                        spacing: 0
                        // A visit to Links needs none of the three editors. Once
                        // opened, keep each one for selection, undo and drafts.
                        readonly property MdEditorPane page: pageHost.item as MdEditorPane
                        readonly property DocsPageDraft draft: draftHost.item as DocsPageDraft
                        readonly property alias snippet: docItemView
                        readonly property alias empty: noPage
                        readonly property var snippetPane: docItemView.item
                        readonly property NoteFindBar find: snippetPane ? snippetPane.find : null
                        readonly property SelectableText snippetSource: snippetPane ? snippetPane.snippetSource : null
                        function ensurePage() { pageHost.active = true; }
                        function ensureDraft() {
                            draftHost.active = true;
                            return documents.draft;
                        }
                        Loader {
                            id: draftHost
                            active: false
                            visible: root.docs && root._creatingPage
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.margins: Theme.sp2xl
                            sourceComponent: DocsPageDraft {
                                id: pageDraft
                                pages: notesList.pages
                                onPasteRequested: if (!root.pasteAttachment()) pageDraft.contentEditor.paste()
                                onCancelled: root.leavePage(() => root.takeFocus())
                                onCommitted: id => {
                                    notesList.setFilter("");
                                    if (id === root.pageId && documents.page) documents.page.load();
                                    root.openPage(id);
                                }
                            }
                        }
                        // Docs with no page open: what to do, in one line.
                        EmptyState {
                            id: noPage
                            objectName: "docs-no-page"
                            visible: root.docs && !root._creatingPage && root.pageId.length === 0 && !root.shownDocData
                            // This is the only visible cell of the document row.
                            // Let the centred text use that row's actual centre.
                            Layout.fillWidth: true
                            Layout.leftMargin: Theme.sp2xl
                            Layout.rightMargin: Theme.sp2xl
                            Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                            Layout.bottomMargin: root._short ? 0 : Theme.px(56)
                            glyph: snippet ? "doc" : "notebook"
                            compact: root._short
                            readonly property bool snippet: root.docTab === "snippet"
                            readonly property bool empty: snippet ? !notesList.catalog.some(r => r.kind === "snippet") : !notesList.pages.length
                            title: I18n.t(snippet ? "knowledge.snippets" : empty ? "docs.noPages" : "knowledge.docs.noPage")
                            line: I18n.t(empty ? (snippet ? "knowledge.snippet.new" : "docs.createPage")
                                               : snippet ? "docs.pickSnippet" : "docs.pickPage")
                            lineLink: empty
                            onLineActivated: root.newNoteAndEdit()
                        }
                        // A snippet's code, to read and select; copy and edit beside
                        // the title.
                        Loader {
                            id: docItemView
                            objectName: "docs-item-view"
                            active: false
                            readonly property var d: root.shownDocData
                            readonly property string tag: d ? d.lang : ""
                            visible: root.docs && root.pageId.length === 0 && !!d
                            onVisibleChanged: if (!visible && documents.find) documents.find.dismiss()
                            onDChanged: if (documents.find) documents.find.dismiss()
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.topMargin: Theme.spLg
                            sourceComponent: ColumnLayout {
                                readonly property alias find: snippetFind
                                readonly property alias snippetSource: snippetText
                                spacing: Theme.spMd
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spMd
                                    Text {
                                        objectName: "docs-item-title"
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: docItemView.d ? (docItemView.d.title || docItemView.d.lang) : ""
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsLg
                                        font.weight: Theme.fwHeading
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        visible: docItemView.tag.length > 0
                                        textFormat: Text.PlainText
                                        text: docItemView.tag
                                        color: Theme.textDim
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsXs
                                    }
                                    PillButton {
                                        objectName: "docs-item-copy"
                                        text: I18n.t("docs.copy")
                                        onClicked: notesList.copyItem(docItemView.d)
                                    }
                                    PillButton {
                                        objectName: "docs-item-edit"
                                        text: I18n.t("knowledge.edit")
                                        onClicked: notesList.editItem(docItemView.d.kind, docItemView.d)
                                    }
                                }
                                NoteFindBar {
                                    id: snippetFind
                                    objectName: "docs-snippet-find"
                                    Layout.alignment: Qt.AlignRight
                                    Layout.preferredWidth: implicitWidth
                                    Layout.preferredHeight: implicitHeight
                                    editor: snippetText
                                    flickable: snippetViewport.contentItem as Flickable
                                }
                                ScrollView {
                                    id: snippetViewport
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    // Match highlights are siblings of the text. Do not let
                                    // them disable ScrollView's single-child size inference.
                                    Layout.preferredWidth: 0
                                    Layout.preferredHeight: 0
                                    contentWidth: snippetText.implicitWidth
                                    contentHeight: snippetText.implicitHeight
                                    clip: true
                                    background: FieldFrame {}
                                    SelectableText {
                                        id: snippetText
                                        objectName: "docs-item-text"
                                        Keys.onPressed: event => {
                                            DesktopKeys.pageByKey(snippetViewport.contentItem as Flickable, event, snippetText);
                                        }
                                        padding: Theme.spMd
                                        textFormat: TextEdit.PlainText
                                        text: docItemView.d ? docItemView.d.code : ""
                                        color: Theme.text
                                        selectionColor: Theme.accentSoft
                                        selectedTextColor: Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsSm
                                        wrapMode: TextEdit.NoWrap
                                    }
                                }
                            }
                        }
                        Loader {
                            id: pageHost
                            active: false
                            visible: root.pageId.length > 0 && !root._creatingPage
                            // Load the first body after both text buffers exist.
                            // Otherwise Qt normalises CRLF and non-breaking spaces.
                            property bool initialized: false
                            onLoaded: initialized = true
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            sourceComponent: MdEditorPane {
                                objectName: "knowledge-page"
                                bare: true
                                mode: root.docs ? "live" : root.viewMode === "edit" ? "edit" : root.viewMode === "live" ? "live" : "split"
                                pageId: pageHost.initialized ? root.pageId : ""
                                onInternalLinkActivated: (kind, target) => root._followLink(kind, target)
                            }
                        }
                    }
                }
            }
        }

        // ── The note's links (DG-072) ─────────────────────────────
        // Beside the note when there is room: the tasks it names, what links
        // here, its links out of Tabless. Sheet order: bold leads with the
        // tasks, quiet with the backlinks; an empty group is not drawn.
        Item {
            id: linksPane
            objectName: "notes-links-pane"
            visible: root.showBacklinks && root._noteShown && root._hasLinks
            Layout.preferredWidth: Theme.px(root._roomForDetails ? 250 : 220)
            Layout.fillHeight: true
            Flickable {
                anchors.fill: parent
                anchors.topMargin: root._short ? Theme.spLg : Theme.px(24)
                anchors.leftMargin: Theme.spMd
                anchors.rightMargin: Theme.spXl
                clip: true
                contentHeight: linksCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ThinScrollBar { cue: true }
                ColumnLayout {
                    id: linksCol
                    width: Math.max(0, parent.width - Theme.spSm)
                    spacing: 0

                    Loader {
                        Layout.fillWidth: true
                        active: linksPane.visible && Style.quiet && root._hasBacklinks
                        visible: active
                        sourceComponent: backlinksGroup
                    }
                    Loader {
                        Layout.fillWidth: true
                        active: linksPane.visible && root._taskRefs.length > 0
                        visible: active
                        sourceComponent: tasksGroup
                    }
                    Loader {
                        Layout.fillWidth: true
                        active: linksPane.visible && !Style.quiet && root._hasBacklinks
                        visible: active
                        sourceComponent: backlinksGroup
                    }
                    Loader {
                        Layout.fillWidth: true
                        active: linksPane.visible && webLinks.total > 0
                        visible: active
                        sourceComponent: externalGroup
                    }
                }
            }
        }
    }

    // ── The groups of the links column (DG-072) ──────────────────────
    component LinksHeader: Text {
        Layout.fillWidth: true
        Layout.bottomMargin: Theme.spSm
        leftPadding: Theme.spMd
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Style.quiet ? Theme.fwBody : Theme.fwTitle
        elide: Text.ElideRight
    }
    component LinksItem: Text {
        id: linkItem
        property string tip: ""
        property bool task: false
        signal activated()
        function escaped(value: string): string {
            return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        }
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.bottomMargin: Theme.spSm
        leftPadding: Theme.spMd
        rightPadding: Theme.spMd
        topPadding: task ? Theme.spMd : Theme.spSm
        bottomPadding: topPadding
        textFormat: Text.PlainText
        color: linkCA.hovered ? Theme.accentStrong : Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Style.quiet ? Theme.fwBody : Theme.fwTitle
        Rectangle {
            z: -1
            anchors.fill: parent
            radius: Theme.radiusMd
            color: linkCA.hovered ? Theme.surfaceCardHover
                : linkItem.task && Style.fills ? Theme.surfaceCard : "transparent"
            border.color: linkCA.hovered ? Theme.borderStrong : "transparent"
        }
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        ClickArea {
            id: linkCA
            onActiveFocusChanged: {
                if (!activeFocus) return;
                for (let p = linkItem.parent; p; p = p.parent) {
                    const viewport = p as Flickable;
                    if (!viewport) continue;
                    DesktopKeys.revealField(viewport, linkItem, Theme.spXs);
                    break;
                }
            }
            label: linkItem.tip.length > 0 ? linkItem.tip : linkItem.text
            showTip: linkItem.tip.length > 0
            tip: linkItem.tip
            role: Accessible.Link
            onActivated: linkItem.activated()
        }
    }

    // Below 1000 px there is no room beside the note: the same groups sit
    // under its text instead of vanishing with no trace (A4-12).
    Component {
        id: inlineLinks
        ColumnLayout {
            objectName: "notes-links-inline"
            spacing: 0
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                Layout.topMargin: Theme.sp2xl
                Layout.bottomMargin: Theme.sp2xl
                color: Theme.border
            }
            Loader { Layout.fillWidth: true; active: root._taskRefs.length > 0; visible: active; sourceComponent: tasksGroup }
            Loader { Layout.fillWidth: true; active: root._hasBacklinks; visible: active; sourceComponent: backlinksGroup }
            Loader {
                Layout.fillWidth: true
                active: webLinks.total > 0
                visible: active
                sourceComponent: externalGroup
            }
        }
    }

    // "APP-101 · В работе": the tasks this note names, with their column now.
    Component {
        id: tasksGroup
        ColumnLayout {
            spacing: 0
            visible: root._taskRefs.length > 0
            LinksHeader { text: I18n.t("notes.tasksInNote") }
            Repeater {
                model: root._taskRefs
                delegate: LinksItem {
                    required property var modelData
                    objectName: "note-task-" + modelData.id
                    task: true
                    readonly property string ticket: modelData.displayKey || modelData.key || modelData.id
                    readonly property string contextLabel: [modelData.profileName, modelData.ambiguous ? modelData.site : ""]
                        .filter(Boolean).join(" · ")
                    readonly property string status: Style.quiet ? String(modelData.statusName).toLowerCase()
                                                                 : String(modelData.statusName)
                    // Bold: the ID bold, the column dimmed (H2-Knowledge, R3-088).
                    textFormat: Text.StyledText
                    text: (Style.quiet ? escaped(ticket) : "<b>" + escaped(ticket) + "</b>")
                          + "<font color=\"" + Theme.textMuted + "\"> · " + escaped(status)
                        + (contextLabel ? " · " + escaped(contextLabel) : "") + "</font>"
                          + (modelData.title ? "<br>" + escaped(modelData.title) : "")
                    tip: ticket + " " + modelData.title + "\n" + modelData.folder
                    maximumLineCount: root._roomForDetails ? 4 : 3
                    onActivated: root._activateTask(modelData)
                }
            }
            Item { Layout.preferredHeight: Theme.sp2xl }
        }
    }

    // What links here: other notes, and tasks that name this note [[Note]].
    Component {
        id: backlinksGroup
        ColumnLayout {
            spacing: 0
            visible: root._hasBacklinks
            LinksHeader { text: I18n.t("notes.backlinks") }
            Repeater {
                model: root._incoming
                delegate: LinksItem {
                    required property var modelData
                    objectName: "incoming-" + modelData.noteId
                    text: modelData.title
                    tip: modelData.title + " — " + modelData.text
                    // The keyboard goes on to the note opened (A4-7).
                    onActivated: root._openLinkedNote({ kind: "note", noteId: modelData.noteId, focus: true })
                }
            }
            Repeater {
                model: root._taskLinks
                delegate: LinksItem {
                    required property var modelData
                    objectName: "note-linked-task-" + modelData.id
                    task: true
                    text: I18n.t("notes.linkedTask").arg(modelData.displayKey || modelData.id)
                        + (modelData.title ? " · " + modelData.title : "")
                    tip: text
                    onActivated: root.taskRequested(modelData.id)
                }
            }
            Item { Layout.preferredHeight: Theme.sp2xl }
        }
    }

    // Links out of Tabless, opened under the usual rules.
    Component {
        id: externalGroup
        ColumnLayout {
            spacing: 0
            visible: webLinks.total > 0
            LinksHeader {
                text: I18n.t("notes.external") + (webLinks.total > webLinks.pageSize ? " · " + webLinks.total : "")
            }
            DesktopField {
                id: linkSearch
                objectName: "note-web-search"
                visible: webLinks.total > webLinks.pageSize
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spMd
                text: webLinks.filter
                placeholderText: I18n.t("notes.findLinks")
                Accessible.name: placeholderText
                color: Theme.text
                placeholderTextColor: Theme.textDim
                background: FieldFrame {}
                font.pixelSize: Theme.fsSm
                rightPadding: clearLinks.visible ? clearLinks.width + Theme.spSm : Theme.spSm
                onTextEdited: webLinks.filter = text
                Keys.onEscapePressed: event => {
                    if (text.length && !inputMethodComposing) webLinks.filter = "";
                    else event.accepted = false;
                }
                Keys.onShortcutOverride: event => {
                    if (event.key === Qt.Key_Escape && text.length && !inputMethodComposing) event.accepted = true;
                }
                IconButton {
                    id: clearLinks
                    visible: linkSearch.text.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.sp2xs
                    glyph: "×"
                    label: I18n.t("settings.search.clear")
                    onActivated: { webLinks.filter = ""; linkSearch.forceActiveFocus(); }
                }
            }
            RowLayout {
                visible: webLinks.matches > webLinks.pageSize
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spMd
                spacing: Theme.spXs
                IconButton {
                    objectName: "note-web-prev"
                    glyph: "‹"
                    enabled: webLinks.offset > 0
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("viewer.prevPage")
                    onActivated: webLinks.step(-1)
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                    text: (webLinks.offset + 1) + "–" + (webLinks.offset + webLinks.rows.length) + " / " + webLinks.matches
                }
                IconButton {
                    objectName: "note-web-next"
                    glyph: "›"
                    enabled: webLinks.offset + webLinks.pageSize < webLinks.matches
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("viewer.nextPage")
                    onActivated: webLinks.step(1)
                }
            }
            LinksHeader {
                visible: webLinks.matches === 0
                text: I18n.t("notes.find.none")
            }
            Repeater {
                model: root._external
                delegate: LinksItem {
                    required property var modelData
                    objectName: "note-web-row"
                    textFormat: Text.PlainText
                    text: modelData.title.length > 0 ? modelData.label + " · " + modelData.title : modelData.label
                    tip: modelData.url
                    onActivated: {
                        if (root._loadedProfileId === AppController.activeProfileId && root._loadedNoteId === AppController.activeNoteId)
                            root._openExternal(modelData.url);
                    }
                }
            }
        }
    }

    // Ctrl+Shift+M — cycle rich → split → source → rich.
    //
    // Was Ctrl+Shift+P, which is also profile.new in the global shortcut
    // catalog: both fired, and which one won depended on where focus was.
    Shortcut {
        sequence: "Ctrl+Shift+M"
        context: Qt.WindowShortcut
        enabled: root._keysOn && root._noteShown && !root._focusInPopup
        onActivated: root._switchNoteMode(root.viewMode === "rich" ? "split" : root.viewMode === "split" ? "edit" : "rich")
    }

    // Notes navigation from the keyboard. step() existed and nothing was bound
    // to it; a new note needed the mouse. Rebindable in Settings → Hotkeys.
    // Not behind the task document or a dialog: there they switched and
    // renamed a note nobody could see (IDIOT-KNOW-4). Main sets keysLive.
    property bool keysLive: true
    readonly property bool _keysOn: root.visible && root.keysLive
    // "notes.new" (Ctrl+Alt+N) is KeyRouter's, from any screen: it goes to
    // Notes and starts one there (runCommand). As a Shortcut here it only
    // worked once Notes was already open (dogfood 2026-10-16).
    Shortcut {
        sequence: root._kbd("notes.next")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root._focusInPopup && sequence.length > 0
        onActivated: root.stepNote(1)
    }
    Shortcut {
        sequence: root._kbd("notes.prev")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root._focusInPopup && sequence.length > 0
        onActivated: root.stepNote(-1)
    }
    // Alt ↓ / Alt ↑, the same from anywhere in Notes and from the text too
    // (dogfood 2026-10-30): the arrows with Alt mean nothing in the editor.
    Shortcut {
        objectName: "notes-next-alt-shortcut"
        sequence: root._kbd("notes.next.alt")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root.docs && !root._focusInPopup && sequence.length > 0
        autoRepeat: true
        onActivated: root.stepNote(1)
    }
    Shortcut {
        objectName: "notes-prev-alt-shortcut"
        sequence: root._kbd("notes.prev.alt")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root.docs && !root._focusInPopup && sequence.length > 0
        autoRepeat: true
        onActivated: root.stepNote(-1)
    }
    // Ctrl+Tab and Ctrl+W (dogfood 2026-10-20). A Shortcut, so the editor's
    // Tab (indent, the next table cell) never sees the Ctrl form. Not while
    // a popup of the note (the "/" menu, a suggestion list) has the keys:
    // the switch would happen behind it.
    readonly property bool _focusInPopup: {
        for (let p = root.Window.activeFocusItem; p; p = p.parent)
            if (p === Overlay.overlay) return true;
        return false;
    }
    readonly property bool _recentKeysOn: root._keysOn && !root.docs && !noteSwitcher.opened && !root._focusInPopup
    readonly property NoteSwitcher switcher: noteSwitcher
    NoteSwitcher {
        id: noteSwitcher
        onChosen: (noteId) => root._openNoteFromKeys(noteId)
    }
    Shortcut {
        objectName: "notes-recent-shortcut"
        sequence: root._kbd("notes.recent")
        context: Qt.WindowShortcut
        enabled: root._recentKeysOn && sequence.length > 0
        onActivated: root.switchRecent(1)
    }
    Shortcut {
        sequence: root._kbd("notes.recentBack")
        context: Qt.WindowShortcut
        enabled: root._recentKeysOn && sequence.length > 0
        onActivated: root.switchRecent(-1)
    }
    Shortcut {
        sequence: root._kbd("notes.close")
        context: Qt.WindowShortcut
        enabled: root._recentKeysOn && sequence.length > 0
        onActivated: root.closeNote()
    }
    Shortcut {
        sequence: root._kbd("notes.rename")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root._focusInPopup && !root._creatingPage && sequence.length > 0
                 && (notesList.listFocused || (!root.docs && AppController.activeNoteId.length > 0) || root.pageId.length > 0)
        onActivated: root.renameShown()
    }
    Shortcut {
        sequence: root._kbd("notes.toggleList")
        context: Qt.WindowShortcut
        enabled: root._keysOn && !root._focusInPopup && sequence.length > 0
        onActivated: root.toggleList()
    }
    // A table's rows and columns (dogfood 2026-10-19): only while the note's
    // text has the keyboard, and only in a table; elsewhere the key is the
    // field's own.
    readonly property bool _tableKeysOn: root._keysOn && editor.activeFocus && root.viewMode !== "live"
    Shortcut {
        sequence: root._kbd("notes.table.rowAbove")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("rowAbove")
    }
    Shortcut {
        sequence: root._kbd("notes.table.rowBelow")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("rowBelow")
    }
    Shortcut {
        sequence: root._kbd("notes.table.columnLeft")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("columnLeft")
    }
    Shortcut {
        sequence: root._kbd("notes.table.columnRight")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("columnRight")
    }
    Shortcut {
        sequence: root._kbd("notes.table.deleteRow")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("deleteRow")
    }
    Shortcut {
        sequence: root._kbd("notes.table.deleteColumn")
        context: Qt.WindowShortcut
        enabled: root._tableKeysOn && sequence.length > 0
        onActivated: root.tableOp("deleteColumn")
    }

    // ── Autocomplete popup ───────────────────────────────────────
    Popup {
        PopupArrival { popup: acPopup; dialog: false }
        id: acPopup
        objectName: "note-completions"
        modal: false
        focus: false
        closePolicy: Popup.CloseOnPressOutside
        padding: 0
        // Wide enough for full tracker keys like "ra-TEL-258998" next to a
        // readable title (dogfood 2026-10-23 #3).
        margins: Theme.spSm
        width: Math.min(Theme.popupWidth(Theme.px(440), Overlay.overlay), Math.max(0, root.width - 2 * margins))
        readonly property real rowHeight: Math.ceil(Math.max(Theme.px(38), 1.35 * (Theme.fsMd + Theme.fsXs) + Theme.spXs))
        readonly property real fullHeight: Math.max(1, root.acMatches.length) * rowHeight + 2 * Theme.spXs
        property real room: root.height
        height: Math.min(room, fullHeight)

        // One key column for every task row: as wide as the longest key.
        readonly property string longestKey: {
            let longest = "";
            for (const m of root.acMatches)
                if (m.kind === "task" && String(m.id).length > longest.length)
                    longest = String(m.id);
            return longest;
        }
        readonly property real keyColW: Math.min(width * 0.43, Math.ceil(acKeyMetrics.advanceWidth) + 2 * Theme.spSm)
        TextMetrics {
            id: acKeyMetrics
            text: acPopup.longestKey
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsXs
            font.weight: Theme.fwTitle
        }

        background: PopupSurface {}

        contentItem: ListView {
            id: acList
            objectName: "note-completions-list"
            anchors.fill: parent
            anchors.margins: Theme.spXs
            clip: true
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            model: root.acMatches
            currentIndex: root.acSelected
            highlightMoveDuration: 0
            highlightResizeDuration: 0
            onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)
            spacing: 0
            delegate: Rectangle {
                id: acRow
                required property var modelData
                required property int index
                readonly property bool selected: index === root.acSelected
                width: ListView.view.width
                height: acPopup.rowHeight
                radius: Theme.radiusSm
                Accessible.role: Accessible.ListItem
                Accessible.name: [modelData.kind === "task" ? modelData.id : "", modelData.label, modelData.sub]
                                      .filter(s => !!s).join(" · ")
                Accessible.selected: acRow.selected
                // rowHighlight and a focusRing bar, like a menu row: panel2 on
                // the popup's panel was 1.05:1 (design audit DES-21).
                color: acRow.selected ? Theme.rowHighlight : "transparent"
                Rectangle {
                    visible: acRow.selected
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3
                    height: parent.height - 2 * Theme.spXs
                    radius: Theme.radiusXs
                    color: Theme.focusRing
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                    spacing: Theme.spMd

                    Rectangle {
                        visible: acRow.modelData.kind === "person"
                        Layout.preferredWidth: Theme.px(22)
                        Layout.preferredHeight: Theme.px(22)
                        radius: width / 2
                        color: acRow.modelData.color || Theme.accent
                        Text {
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: {
                                const parts = (acRow.modelData.label || "").split(/\s+/);
                                return (parts[0] ? parts[0][0] : "") + (parts[1] ? parts[1][0] : "");
                            }
                            color: Theme.textOnAccent
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                    }
                    // Layout.* sizes: a plain width is ignored in a RowLayout,
                    // which collapsed the badge and let the key spill over the title.
                    Rectangle {
                        visible: acRow.modelData.kind === "task"
                        Layout.preferredWidth: acPopup.keyColW
                        Layout.preferredHeight: Theme.px(18)
                        radius: Theme.radiusSm
                        color: "transparent"
                        border.color: Theme.accent; border.width: 1
                        Text {
                            anchors.centerIn: parent
                            width: Math.max(0, parent.width - 2 * Theme.spXs)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideMiddle
                            textFormat: Text.PlainText
                            text: acRow.modelData.id
                            color: Theme.accentStrong
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                    }
                    Rectangle {
                        visible: acRow.modelData.kind === "heading"
                        Layout.preferredWidth: Theme.px(22)
                        Layout.preferredHeight: Theme.px(18)
                        radius: Theme.radiusSm
                        color: "transparent"
                        border.color: Theme.heading; border.width: 1
                        Text {
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "⌗"
                            color: Theme.heading
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwTitle
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            textFormat: Text.PlainText
                            text: acRow.modelData.label
                            color: Theme.text
                            font.pixelSize: Theme.fsMd
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            visible: (acRow.modelData.sub || "").length > 0
                            textFormat: Text.PlainText
                            text: acRow.modelData.sub || ""
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            elide: acRow.modelData.kind === "note" ? Text.ElideMiddle : Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: if (!AppController.keyboardNavigation) root.acSelected = acRow.index
                    onClicked: { root.acSelected = acRow.index; root._commitAutocomplete(); }
                }
            }
        }
    }

    // ── Persistence (mirror DocsView's _persisting / _reloading) ────
    property bool _loadedOnce: false
    property bool _persisting: false
    property bool _reloading:  false
    property string _savedAgo: ""

    Timer {
        id: persistTimer
        interval: 250
        repeat: false
        onTriggered: root._persistNow()
    }
    Timer {
        id: savedAgoTimer
        interval: 5000
        repeat: false
        onTriggered: root._savedAgo = ""
    }

    function _scheduleSave() {
        if (!_loadedOnce || _reloading) return;
        persistTimer.restart();
    }
    function _persistNow() {
        if (!_loadedOnce || _reloading || _persisting || root._loadedProfileId !== AppController.activeProfileId
                || root._loadedNoteId !== AppController.activeNoteId) return;
        const plain = editor.text;
        const text = Source.withEdit(root._loadedBody, root._loadedText, plain);
        const fresh = AppController.notesState;
        if (fresh !== root._loadedBody && fresh !== text) {
            root._keepConcurrentEdit(plain);
            root._loadFromController();
            return;
        }
        _persisting = true;
        try {
            AppController.notesState = text;
            // The first real keystroke can adopt an untitled orphan.
            root._loadedNoteId = AppController.activeNoteId;
            root._loadedBody = AppController.notesState;
            root._loadedText = plain;
        } finally { _persisting = false; }
        _savedAgo = I18n.t("notes.saved");
        savedAgoTimer.restart();
    }
    // Following a [[link]] or a #TICKET from the preview.
    //
    // A [[target]] used to mean a heading in this document, because a profile
    // had one document. It now means a note first and a heading second, and
    // when it means neither it is an offer to write the note somebody clearly
    // expected to exist.
    signal taskRequested(string taskId)
    signal taskNoteRequested(var hit)
    signal meetingRequested(var occurrence)
    signal taskInProfileRequested(string profileId, string taskId)
    function _activateTask(row) {
        root._flushPending();
        if (row.profileId === AppController.activeProfileId) root.taskRequested(row.id);
        else root.taskInProfileRequested(row.profileId, row.id);
    }
    signal personRequested(string personId)
    // "Import Markdown" under an empty list (A4-25): Main owns the picker.
    signal importRequested()

    KnowledgeLinks {
        id: linkRouter
        fromNote: root._noteShown
        documentId: root._noteShown ? AppController.activeNoteId : root.pageId
        onTaskFound: row => root._activateTask(row)
        onNoteFound: hit => root._openLinkedNote(hit)
        onCreateRequested: address => {
            const source = linkRouter.source;
            root._flushPending();
            if (linkRouter.source !== source) return;
            const id = AppController.createNoteForLink(address, linkRouter.fromNote);
            if (id) linkRouter.follow(address);
            else AppController.showToast(I18n.t("notes.link.noNote").arg(address));
        }
    }

    function _followLink(kind, target) {
        // A ticket in a note is a task: opening it is the whole reason for
        // writing #HEAP-12 rather than the title. MdHtml calls it "task".
        if (kind === "task" || kind === "ticket") {
            if (!linkRouter.tryTask(target)) root.taskRequested(target);
            return;
        }
        if (kind === "person") {
            const pid = AppController.personIdForHandle(target);
            if (pid.length > 0) root.personRequested(pid);
            return;
        }
        // A #tag lists the notes that carry it.
        if (kind === "tag") {
            notesList.setFilter("#" + target);
            return;
        }
        if (kind !== "note") return;
        if (root.pageId && String(target).startsWith("#")) {
            const heading = String(target).substring(1).split("|")[0];
            const body = root._documents.page._body();
            const offset = AppController.noteHeadingOffset(body, heading);
            if (offset >= 0) {
                root._documents.page.revealLine(body.substring(0, offset).split("\n").length - 1);
                return;
            }
        }
        linkRouter.follow(target);
    }

    function _openLinkedNote(hit) {
        if (!root._noteShown) {
            root._flushPending();
            AppController.openQuickNoteRequested(AppController.activeProfileId, hit.noteId, hit.sourceLine ?? -1);
            return;
        }
        // Followed from the keyboard (a link's Tab stop, A4-7): the keyboard
        // goes on to the note opened, not a link of the one left.
        const f = root.Window.activeFocusItem;
        const fromKeys = hit.focus || (!!f && f.objectName === "mdLinkStop");
        if (hit.kind === "note") {
            const owner = AppController.activeProfileId;
            root._flushPending();
            AppController.activeNoteId = hit.noteId;
            if (hit.sourceLine !== undefined && hit.sourceLine >= 0) {
                Qt.callLater(function() {
                    if (root.visible && root._noteShown && AppController.activeProfileId === owner
                            && AppController.activeNoteId === hit.noteId) root._jumpToLine(hit.sourceLine + 1);
                });
            } else {
                if (fromKeys) Qt.callLater(function() {
                    if (root.visible && root._noteShown && AppController.activeProfileId === owner
                            && AppController.activeNoteId === hit.noteId && !root._focusInPopup) root.takeFocus();
                });
            }
            return;
        }
        if (hit.kind === "heading") {
            // [[Note#Heading]] can name another note; open it first.
            if (hit.noteId && hit.noteId !== AppController.activeNoteId) {
                root._flushPending();
                AppController.activeNoteId = hit.noteId;
            }
            const off = AppController.noteHeadingOffset(editor.text, hit.heading);
            if (off >= 0) root._jumpToOffset(off);
            return;
        }
    }

    property string _loadedNoteId: ""
    property string _loadedProfileId: ""
    property string _loadedBody: ""
    property string _loadedText: ""
    function _keepConcurrentEdit(text) {
        if (_persisting || text === root._loadedText || text === AppController.notesState) return;
        const raw = Source.withEdit(root._loadedBody, root._loadedText, text);
        if (raw === AppController.notesState) return;
        _persisting = true;
        try {
            AppController.preserveEditorDraft(root._loadedProfileId, root._activeTitle, raw);
        } finally { _persisting = false; }
    }
    function _loadFromController() {
        _reloading = true;
        // This load computes links and attachments once below. Cancel the
        // previous note's pending scans before replacing the editor contents.
        linksTimer.stop();
        referencesTimer.stop();
        if (root._insertMenu && root._insertMenu.visible) {
            root._insertMenu.cancelRefocus();
            root._insertMenu.slashAt = -1;
            root._insertMenu.close();
        }
        const next = AppController.notesState || "";
        const switched = root._loadedProfileId !== AppController.activeProfileId || root._loadedNoteId !== AppController.activeNoteId;
        const previousVersion = root._blocks ? root._blocks._loadVersion : -1;
        if (switched) {
            root._incomingDirty = true;
            // Revoke permission before any binding sees the incoming text.
            mdDocument.allowRemoteImages = false;
            if (root._blocks) {
                root._blocks.document.allowRemoteImages = false;
                // Do not retain another profile's inactive document or Undo.
                if (root.viewMode !== "live") liveHost.active = false;
            }
            mdDocument.ownOutline = false;
            if (root._loadedOnce) root._hideAutocomplete();
            if (root._incidentShare && root._incidentShare.visible) root._incidentShare.close();
        }
        if (!switched && root._loadedNoteId.length > 0 && editor.length > 0) {
            // The same note, changed from outside — a quick-capture append, an
            // import. Replace only what differs, so the caret stays where the
            // reader left it and Ctrl+Z still has the history (and can take the
            // outside change back too). Setting `text` reset both.
            const old = editor.text;
            if (old !== next && AppController.noteUpdateUsesAppHistory()) {
                // A synthetic editor undo would drop links while leaving
                // the new cards behind. Let the app undo the whole operation.
                const caret = editor.cursorPosition;
                editor.text = next;
                editor.cursorPosition = Math.min(caret, editor.length);
            } else if (old !== next) root._replaceSource(next, true);
        } else if (switched && !editor.inputMethodComposing && livePreview.highlighter.loadLargeSource(editor, next)) {
            editor.deselect();
            editor.cursorPosition = 0;
        } else {
            editor.text = next;
        }
        if (switched) {
            if (root._loadedOnce && root.viewMode === "live" && root._blocks._loadVersion === previousVersion)
                root._blocks.reload();
            if (editor.canUndo || editor.canRedo) mdDocument.clearEditorHistory(editor.textDocument);
            root._pastedPictureText = "";
            // Restoring an old selection first can lay out the far end of
            // a long note before the search hit takes us to its own line.
            const restored = !root._lineJumpPending() && root._restoreCaret();
            editor.hasLocation = (restored && root.viewMode !== "live") || editor.activeFocus;
        }
        root._loadedNoteId = AppController.activeNoteId;
        root._loadedProfileId = AppController.activeProfileId;
        root._loadedBody = next;
        root._loadedText = editor.text;
        if (previewHost.visible) mdDocument.text = next;
        _reloading = false;
        root._refreshTitle();
        if (root.viewMode === "live") root._wiki = AppController.wikiTargets(next);
        else root._wiki = ({});
        root._refreshLinks(next);
        root._refreshAttachments(next);
    }
    // Markdown editing, in C++ so the rules can be tested directly rather
    // than only by driving the UI.
    MarkdownEditorController {
        id: mdEditor
        target: editor.textDocument
        cursorPosition: editor.cursorPosition
        selectionStart: editor.selectionStart
        selectionEnd: editor.selectionEnd
        // Only the editor can move its own cursor, so the controller asks.
        onSelectionRequested: (start, end) => {
            if (start === end) editor.cursorPosition = start;
            else editor.select(start, end);
        }
    }

    // Parses once per change and serves every question about the document:
    // the rendered rows, the outline, and which row a line belongs to.
    MdDocument {
        id: mdDocument
        property bool ownOutline: false
        onParsed: ownOutline = previewHost.visible
        allowRemoteImages: false
        // Relative image paths resolve here; absolute local paths work anywhere.
        imageBaseDir: AppController.dataDir + "/attachments"
        palette: Theme.mdPalette
        ticketTitles: previewHost.active ? AppController.taskTitles : ({})
        // No preview on screen, no parse per pause; lookups still parse.
        live: previewHost.visible
    }
    Binding {
        when: previewHost.visible
        target: mdDocument
        property: "text"
        value: previewHost.visible ? editor.text : ""
    }

    // A pending edit is only in the editor until the 250 ms debounce fires.
    // Switching away keeps the editor alive. Commit to its owner before
    // the next view or profile can issue its own edits.
    function _flushPending() {
        if (root._taskPane) root._taskPane.flush();
        if (root._blocks) root._blocks.flush();
        // The open page's last words too: a profile switch flushes through
        // here (IDIOT-KNOW-1).
        if (root._documents && root._documents.page) root._documents.page.flush();
        if (!persistTimer.running) return;
        persistTimer.stop();
        _persistNow();
    }

    Component.onCompleted: {
        root._draftOwner = AppController.activeProfileId;
        viewMode = _readViewMode();
        if (root.docs || root.pageId) docsHost.active = true;
        if (root.pageId) root._documents.ensurePage();
        root._prepareMode();
        _loadFromController();
        _loadedOnce = true;
        root._docsPage = root._savedPage();
        if (root.docs && root.docTab === "page" && !root.requestedPage && !root.pageId)
            root.pageId = root._docsPage;
        // A palette hit that opened Notes for the first time: the binding's
        // first value does not fire the change handler.
        if (requestedPage.length > 0) Qt.callLater(root._consumePage);
        if (requestedHit) Qt.callLater(root._consumeJump);
        if (requestedFilter.length > 0) Qt.callLater(root._consumeFilter);
    }
    Component.onDestruction: _flushPending()
    // Quit is not covered by onDestruction: the engine tears down its root
    // objects and the AppController singleton in an unspecified order, and
    // ~AppController's own flushSave() may already have run by then. Flush
    // here, while both are alive, and push the debounced state.json write.
    Connections {
        target: Qt.application
        function onAboutToQuit() {
            if (root._workedInNote) root._rememberCaret();
            root._flushPending();
            AppController.flushSave();
        }
    }
    // Review the sanitised incident report before copying anything.
    property var _incidentShare: null
    readonly property Component _incidentFactory: Dialog {
        id: incidentShare
        objectName: "incident-share"
        property string preview: ""
        parent: Overlay.overlay
        anchors.centerIn: parent
        title: I18n.t("notes.incident.preview")
        width: Theme.popupWidth(Theme.px(590), parent)
        height: visible ? Theme.popupHeight(implicitHeaderHeight + implicitFooterHeight + 2 * (padding + spacing)
            + incidentHint.implicitHeight + Theme.spMd + Theme.px(300), parent) : 0
        padding: Theme.inset
        modal: true
        focus: true
        onClosed: incidentShare.preview = ""
        Overlay.modal: ModalScrim {}
        PopupArrival { popup: incidentShare }
        background: ModalSurface {}
        header: DialogHeader { text: incidentShare.title }
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            Text {
                id: incidentHint
                Layout.fillWidth: true
                Layout.preferredWidth: Math.max(0, incidentShare.width - 2 * incidentShare.padding)
                text: I18n.t("notes.incident.review")
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                font.family: Theme.fontUi
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                ScrollBar.vertical: ThinScrollBar {}
                clip: true
                TextArea {
                    id: incidentText
                    ContextMenu.menu: TextEditMenu { editor: incidentText }
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.PlainText
                    text: incidentShare.preview
                    wrapMode: TextEdit.WrapAnywhere
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.family: Theme.fontMono
                }
            }
        }
        footer: DialogFooter {
            PillButton { text: I18n.t("common.cancel"); onClicked: incidentShare.close() }
            PillButton {
                text: I18n.t("textmenu.copy")
                primary: true
                onClicked: {
                    if (!incidentShare.opened || !incidentShare.preview || root._loadedProfileId !== AppController.activeProfileId
                            || root._loadedNoteId !== AppController.activeNoteId) return;
                    AppController.copyToClipboard(incidentShare.preview);
                    incidentShare.close();
                    AppController.showToast(I18n.t("settings.theme.copied"));
                }
            }
        }
    }
    Connections {
        target: AppController
        // Before the active note changes, while the old one is still active:
        // the debounced keystrokes go into the note they were typed in, not the
        // one about to be opened. Without this a "+" pressed inside the 250 ms
        // window moved the draft into the new note and emptied the old one.
        function onAboutToChangeActiveNote() {
            root._rememberCaret();
            root._flushPending();
        }
        // An export or a search is about to read the whole profile.
        function onFlushEditorsRequested() { root._flushPending() }
        function onNotesStateChanged() {
            if (!root._loadedOnce || root._persisting || root._reloading) return;
            if (root._loadedProfileId === AppController.activeProfileId && root._loadedNoteId === AppController.activeNoteId) {
                if (root._loadedBody === AppController.notesState) return;
                if (root.viewMode === "live") root._blocks.flush();
                if (persistTimer.running) {
                    persistTimer.stop();
                    root._keepConcurrentEdit(editor.text);
                }
            }
            root._loadFromController();
            root._hideAutocomplete();
        }
    }
}
