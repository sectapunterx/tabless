pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "MarkdownSource.js" as Source
import "PopupStack.js" as PopupStack
import "PlainText.js" as Plain
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import QtQuick.Dialogs
import TodoCpp

// The list of notes, beside the one being edited.
//
// Notes were one document per profile, so this pane had nothing to show and did
// not exist. Now that a profile holds many, the editor needs something that
// says which one is open and lets another be reached without a search.
//
// Pinned notes first, then folders, then loose notes — the order somebody
// scanning for a note actually uses, rather than the order they were created.
Rectangle {
    id: root

    property string filter: ""
    readonly property bool filtering: filterField.activeFocus && !!filterField.text
    // "notes": the notes alone. "docs": the pages, snippets, links and
    // contacts (Knowledge is two screens, DG-070 revised).
    property string mode: "notes"
    readonly property bool docs: root.mode === "docs"
    property string docTab: "page"
    readonly property bool links: root.docs && root.docTab === "ref"
    readonly property bool firstLink: root.links && root.addingLink && !root.linkCount && !root.filter
    readonly property bool fullList: root.links || (root.docs && root.docTab === "contact")
    signal createPageRequested(string parentId)
    signal editPageRequested(string id)
    property var collapsedPages: []
    property var pages: []
    property int linkCount: 0
    // Keep an unfiltered tree for the parent picker, search and breadcrumbs.
    // Resolve each node once, preserving sibling rank and existing nesting.
    function _pageTree() {
        const dp = AppController.docPages;
        const children = Object.create(null);
        const seen = Object.create(null);
        const all = [], out = [];
        const idRole = dp.roleOf("id"), titleRole = dp.roleOf("title");
        const rankRole = dp.roleOf("rank"), parentRole = dp.roleOf("parentId");
        for (let i = 0; i < dp.rowCount(); ++i) {
            const idx = dp.index(i, 0);
            const p = { id: String(dp.data(idx, idRole)), name: String(dp.data(idx, titleRole)),
                        parentId: String(dp.data(idx, parentRole) || ""), rank: Number(dp.data(idx, rankRole)) };
            all.push(p);
            if (!children[p.parentId]) children[p.parentId] = [];
            children[p.parentId].push(p);
        }
        for (const id in children) children[id].sort((a, b) => a.rank - b.rank);
        function visit(p, depth, ancestors) {
            if (seen[p.id]) return;
            seen[p.id] = true;
            p.depth = depth;
            p.path = ancestors ? ancestors + " / " + p.name : p.name;
            const subtree = children[p.id] || [];
            p.hasChildren = subtree.length > 0;
            out.push(p);
            for (const c of subtree) visit(c, depth + 1, p.path);
        }
        for (const p of children[""] || []) visit(p, 0, "");
        // An imported page with a missing parent must still be reachable.
        for (const p of all) if (!seen[p.id]) visit(p, 0, "");
        return out;
    }
    function ancestors(id) {
        const path = [];
        let current = root.pages.find(p => p.id === id);
        while (current && current.parentId && current.depth > 0) {
            const child = current;
            current = root.pages.find(p => p.id === child.parentId && p.depth < child.depth);
            if (current) path.unshift(current);
        }
        return path;
    }
    function revealPage(id) {
        root.rebuildNow();
        const ids = root.ancestors(id).map(p => p.id);
        if (root.collapsedPages.some(k => ids.includes(k)))
            root.collapsedPages = root.collapsedPages.filter(k => !ids.includes(k));
        root._activeRowItem();
    }
    function togglePage(id) {
        root.collapsedPages = root.collapsedPages.includes(id)
            ? root.collapsedPages.filter(k => k !== id) : root.collapsedPages.concat([id]);
    }
    // Task notes read and write the ticket's local field, never the active
    // standalone note. An explicit scope keeps its own search and cursor.
    property bool taskScope: false
    property string previousQuery: ""
    property int afterTaskRemoval: -1
    // The list itself may be folded on a narrow screen. The current
    // workspace still needs its page tree and keyboard navigation.
    property bool workspaceVisible: root.visible
    readonly property bool taskNotesActive: root.workspaceVisible && !root.docs
    property var reader: null
    property var taskRows: []
    property int taskNoteCount: 0
    readonly property bool _countOnly: !root.taskScope && !root.filter.trim()
    property string taskCursor: ""
    readonly property string quickDraft: !root.docs && root.visible && AppController.activeProfileId
        && WorkContext.revision >= 0 ? AppController.quickNoteDraft().text || "" : ""
    readonly property bool draftMatches: !root.taskScope && !!root.quickDraft && (!root.filter.trim()
        || root.quickDraft.toLowerCase().includes(root.filter.trim().toLowerCase()))
    function openQuickDraft() {
        const draft = WorkContext.history.identify("quick", "");
        const point = WorkContext.point(draft);
        if (point) WorkContext.open(point);
    }
    readonly property bool tasksExpanded: !root.docs && (root.taskScope || (!!root.filter.trim() && root.taskRows.length > 0))
    readonly property var displayRows: {
        if (!root.docs) return root.taskScope ? root.taskRows
            : root.tasksExpanded ? root.taskRows.concat(root.rows) : root.rows;
        const rows = root.rows.filter(r => r.kind === root.docTab);
        if (root.links) {
            const pinned = rows.filter(r => r.pinned), rest = rows.filter(r => !r.pinned);
            if (pinned.length) pinned.unshift({kind: "header", label: I18n.t("docs.pinGroup"), first: true,
                count:pinned.length, icon:"star"});
            if (rest.length) rest.unshift({kind: "header", first: !pinned.length, count:rest.length,
                label: I18n.t(pinned.length ? "docs.otherLinks" : "knowledge.refs")});
            return pinned.concat(rest);
        }
        if (root.docTab !== "page" || root.filter.trim().length) return rows;
        let folded = -1;
        return rows.filter(r => {
            if (folded >= 0 && r.depth > folded) return false;
            folded = root.collapsedPages.includes(r.id) ? r.depth : -1;
            return true;
        });
    }
    onDocTabChanged: {
        root.setFilter("");
        list.positionViewAtBeginning();
    }
    onModeChanged: root.loadMode()
    // The doc page open in the document, so its row reads as the open one.
    property string openPageId: ""

    // Bumped by the model so the grouping rebuilds.
    property int rev: 0

    signal noteActivated(string id)
    signal taskNoteRequested(var hit)
    signal taskNoteSelected(var hit, bool edit)
    signal taskListRequested()
    onNoteActivated: root.clearTaskSelection()
    signal noteMatchActivated(string id, int offset)
    signal copyNoteLinkRequested(string id, string title, string folder)
    // A note's "Экспорт в .md" (R2-062): where to, then one file.
    function exportNote(id: string, title: string) {
        if (noteExportDialog.visible || AppController.notes.indexOfId(id) < 0) return;
        noteExportDialog.owner = AppController.activeProfileId;
        noteExportDialog.noteId = id;
        const name = title.replace(/[\\/:*?"<>|]/g, " ").trim() || "note";
        noteExportDialog.currentFile = "file:///" + encodeURIComponent(name) + ".md";
        noteExportDialog.open();
    }
    FileDialog {
        id: noteExportDialog
        property string noteId: ""
        property string owner: ""
        fileMode: FileDialog.SaveFile
        nameFilters: ["Markdown (*.md)", I18n.t("settings.net.allFiles")]
        defaultSuffix: "md"
        title: I18n.t("notes.menu.export")
        onAccepted: {
            if (noteExportDialog.owner === AppController.activeProfileId
                    && AppController.notes.indexOfId(noteExportDialog.noteId) >= 0)
                AppController.requestNotesExport(selectedFile, "", noteExportDialog.noteId);
            else AppController.showToast(I18n.t("notes.export.changed"));
        }
    }
    // Let the view finish saving its open editor before changing the id.
    signal newNoteRequested()
    // Return on the list: the caret into the document on screen
    // (IDIOT-KNOW-7/8).
    signal editRequested()
    // Esc on an empty filter: back to the note, drawn, not into its text
    // (A4-6).
    signal documentRequested()
    // "Import Markdown…" under the empty list (A4-25).
    signal importRequested()
    // Notes → Импорт (dogfood 2026-10-23 #9): "file" (a table from any file),
    // "clipboard", "text" (a .md / .txt as a note as it is).
    signal tableImportRequested(string what)
    // Knowledge (APP-269): Docs live in the same list — the reference links
    // pinned at the top, the doc pages and the snippets below the notes.
    signal refActivated(string url)
    signal pageActivated(string id)
    // A snippet is shown in the document pane (APP-290), its code to read;
    // a link has nothing inside but its address, so it opens.
    signal itemShown(var row)
    // "snippet:<idx>": the row the document shows.
    property string shownKey: ""
    signal contactActivated(string handle)

    // The Docs catalogue, read as it is stored: nothing is moved or copied,
    // so nothing of it can be lost on the way to Knowledge.
    // What a row holds, copied — a double click on any row (APP-290): a
    // page's text, a snippet's code, a link's address, a contact's handle.
    function copyItem(r) {
        if (!r) return;
        let text = "", what = "";
        if (r.kind === "page") { text = AppController.docPageBody(r.id); what = r.name || r.title || ""; }
        else if (r.kind === "snippet") { text = AppController.expandSnippet(String(r.code || "")); what = r.title || r.lang || ""; }
        else if (r.kind === "ref") { text = String(r.url || ""); what = text; }
        else if (r.kind === "contact") { text = String(r.handle || ""); what = text; }
        if (text.length === 0) return;
        AppController.copyToClipboard(text);
        // Keep a recognisable public address in the confirmation. Long
        // links, account identifiers and query parameters stay off toasts.
        const hideAddress = r.kind === "ref" && (what.length > 92 || /[?#@]/.test(what));
        AppController.showToast(hideAddress ? I18n.t("docs.addressCopied") : I18n.t("docs.toast.copied").arg(what));
    }
    function editItem(kind, data) {
        if (!root._docDialog) root._docDialog = root._docDialogFactory.createObject(root);
        root._docDialog.openFor(kind, data);
    }

    // Never use the position alone as the identity of a saved draft,
    // a palette result or the snippet on screen. Parsing is shared with
    // the local search index and only repeated when the source changes.
    property var catalog: []
    function loadMode() {
        // mode changes before dependent bindings finish. Read the new
        // catalogue before building the first tab, even without a filter.
        root.catalog = root.mode === "docs" ? DocsCatalog.rows(AppController.docsState) : [];
        root.rebuildNow();
        root.refreshTaskNotes(true);
    }
    signal snippetSaved(string previousKey, string itemId)
    function catalogItem(key) {
        return key ? root.catalog.find(r => r.catalogKey === key) || null : null;
    }
    function resolveSnippet(at) {
        if (!at) return null;
        const live = root.catalogItem(at.catalogKey) || root.catalogItem(at.previousKey);
        if (live) return live;
        // Pre-id catalogues may be edited externally in place. Follow only
        // an unambiguous change of code, never a neighbour after removal.
        if (at.itemId || !at.unique || root.catalog.length !== at.count) return null;
        const possible = root.catalog.filter(r => r.kind === "snippet" && !r.itemId
            && r.title === at.title && r.lang === at.lang);
        return possible.length === 1 && possible[0].idx === at.idx ? possible[0] : null;
    }
    function snapshotSnippet(r, previousKey) {
        return {catalogKey: r.catalogKey, previousKey: previousKey || "", itemId: r.itemId, idx: r.idx,
            title: r.title, lang: r.lang, count: root.catalog.length,
            unique: !r.itemId && root.catalog.filter(sn => sn.kind === "snippet"
                && sn.title === r.title && sn.lang === r.lang).length === 1};
    }
    function revealCatalogItem(key) {
        root.setFilter("");
        root.rebuildNow();
        const i = root.displayRows.findIndex(r => r.catalogKey === key);
        if (i < 0) return;
        list.currentIndex = i;
        list.positionViewAtIndex(i, ListView.Contain);
        if (root.docTab !== "snippet") list.forceActiveFocus(Qt.TabFocusReason);
    }
    // "RFC 9110" → tag "RFC", number "9110"; a ref without a number is its tag.
    // Only a short code is a tag: "OpenAPI 3.1" was cut to "Open" (R3-089);
    // a longer word names its kind by its "API" ending, else "REF".
    function _splitRef(ref) {
        const m = /^(\S+)\s+(.+)$/.exec(String(ref || "").trim());
        const r = m ? { tag: m[1], rest: m[2] } : { tag: String(ref || "").trim(), rest: "" };
        if (r.tag.length > 4) r.tag = /api$/i.test(r.tag) ? "API" : "REF";
        return r;
    }

    // Pin or unpin a reference of the catalogue (DG-073): only pinned ones
    // stand in Закреплено at rest; the rest come up in the search and Ctrl+K.
    // The blob is rewritten as read, with only this one flag changed.
    function setRefPinned(sectionIdx, itemIdx, pinned) {
        const d = root._docsForWrite();
        if (!d) return;
        const sec = d.sections[sectionIdx];
        const it = sec && (sec.items || [])[itemIdx];
        if (!it || !!it.pinned === pinned) return;
        if (pinned) it.pinned = true;
        else delete it.pinned;
        root._writeDocs(d, pinned ? "docs.toast.linkPinned" : "docs.toast.linkUnpinned", it.title || it.url);
    }
    function pinItem(row) {
        const current = root.catalogItem(row.catalogKey);
        if (!current || current.kind !== "ref" || row.pinned !== current.pinned) return;
        root.setRefPinned(current.sec, current.item, !current.pinned);
    }
    function deleteItem(row) {
        const current = root.catalogItem(row.catalogKey);
        if (!current || current.kind !== row.kind) return;
        if (row.kind === "snippet") root.deleteSnippet(current.idx);
        else if (row.kind === "ref") root.deleteRef(current.sec, current.item);
        else if (row.kind === "contact") root.deleteContact(current.idx);
    }

    // Snippets are kept in the same catalogue blob; `idx` is the place in its
    // `snippets`, -1 for a new one at the end. Undoable, like the old Docs.
    function _docsForWrite() {
        const raw = AppController.docsState || "";
        try {
            const d = raw.length ? JSON.parse(raw) : {};
            if (d && typeof d === "object" && !Array.isArray(d)
                && ["sections", "snippets", "contacts"].every(k => d[k] === undefined || Array.isArray(d[k]))
                && (d.sections || []).every(s => s && typeof s === "object" && !Array.isArray(s)
                    && (s.items === undefined || Array.isArray(s.items)))) {
                if (!d.sections) d.sections = [];
                if (!d.snippets) d.snippets = [];
                if (!d.contacts) d.contacts = [];
                return d;
            }
        } catch (e) {}
        AppController.showToast(I18n.t("docs.catalogUnreadable"));
        return null;
    }
    function _writeDocs(d, toastKey, name) {
        const label = I18n.t(toastKey).arg(name);
        AppController.setDocsStateUndoable(JSON.stringify(d), label);
        AppController.showToast(label);
    }
    function saveSnippet(idx, title, lang, code) {
        const d = root._docsForWrite();
        if (!d) return;
        const isNew = idx < 0;
        const sn = isNew ? ({}) : d.snippets[idx];
        if (!sn) return;
        const original = !isNew && root.catalog.find(r => r.kind === "snippet" && r.idx === idx);
        if (!sn.id) sn.id = DocsCatalog.newItemId();
        sn.title = title;
        sn.lang = lang;
        sn.code = code;
        if (isNew) d.snippets.push(sn);
        root._writeDocs(d, isNew ? "docs.toast.snippet.created" : "docs.toast.snippet.saved", title);
        if (original) root.snippetSaved(original.catalogKey, String(sn.id));
    }
    function deleteSnippet(idx) {
        const d = root._docsForWrite();
        if (!d || idx < 0 || idx >= d.snippets.length) return;
        const title = String(d.snippets[idx].title || "");
        d.snippets.splice(idx, 1);
        root._writeDocs(d, "docs.toast.snippet.deleted", title);
    }
    // A link of the catalogue: `sec`/`item` place it, sec < 0 is a new one,
    // filed in the first section (made if there is none).
    function saveRef(sec, item, title, ref, url) {
        const d = root._docsForWrite();
        if (!d) return;
        let it = null;
        if (sec >= 0 && d.sections[sec] && (d.sections[sec].items || [])[item]) {
            it = d.sections[sec].items[item];
        } else {
            if (sec >= 0) return false;
            if (d.sections.some(s => s && (s.items || []).some(i => i && i.url === url
                    && i.title === title && String(i.ref || "") === ref))) {
                AppController.showToast(I18n.t("docs.linkExists"));
                return true;
            }
            if (d.sections.length === 0)
                d.sections.push({ id: "links", title: I18n.t("knowledge.refs"), items: [] });
            if (!Array.isArray(d.sections[0].items)) d.sections[0].items = [];
            it = {id: DocsCatalog.newItemId()};
            d.sections[0].items.push(it);
        }
        const isNew = sec < 0;
        it.title = title;
        it.ref = ref;
        it.url = url;
        root._writeDocs(d, isNew ? "docs.toast.created" : "docs.toast.saved", title || url);
        return true;
    }
    function deleteRef(sec, item) {
        const d = root._docsForWrite();
        if (!d || !d.sections[sec] || !(d.sections[sec].items || [])[item]) return;
        const it = d.sections[sec].items[item];
        d.sections[sec].items.splice(item, 1);
        root._writeDocs(d, "docs.toast.deleted", String(it.title || it.url || ""));
    }
    function saveContact(idx, name, role, handle) {
        const d = root._docsForWrite();
        if (!d) return;
        const isNew = idx < 0;
        const c = isNew ? {id: DocsCatalog.newItemId()} : d.contacts[idx];
        if (!c) return;
        c.name = name;
        c.role = role;
        c.mattermost = handle;
        if (isNew) d.contacts.push(c);
        root._writeDocs(d, isNew ? "docs.toast.contact.added" : "docs.toast.contact.saved", name);
    }
    function deleteContact(idx) {
        const d = root._docsForWrite();
        if (!d || idx < 0 || idx >= d.contacts.length) return;
        const name = String(d.contacts[idx].name || "");
        d.contacts.splice(idx, 1);
        root._writeDocs(d, "docs.toast.contact.deleted", name);
    }
    function newPage() { root.createPageRequested(""); }
    property bool addingLink: false
    readonly property bool linkDirty: root.addingLink && (address.text.length > 0 || linkTitle.text.length > 0)
    readonly property bool docsDirty: root.linkDirty || (!!root._docDialog && root._docDialog.dirty)
    function snapshotDrafts() {
        return {
            link: root.linkDirty ? [address.text, linkTitle.text] : null,
            dialog: root._docDialog && root._docDialog.dirty
                ? { kind: root._docDialog.kind, at: root._docDialog.at, fields: root._docDialog.fields() } : null
        };
    }
    function restoreDrafts(state) {
        if (state.link) {
            root.addingLink = true;
            address.text = state.link[0];
            linkTitle.text = state.link[1];
        }
        if (state.dialog) {
            root.editItem(state.dialog.kind, state.dialog.at);
            root._docDialog.restoreFields(JSON.parse(state.dialog.fields));
        }
    }
    function resetDrafts() {
        discard.close();
        root._docDialog?.close();
        removeBranch.close();
        root._renamePopup?.close();
        root._pageRenamePopup?.close();
        root._folderPopup?.close();
        // A native Save As panel can outlive a profile switch. Never
        // resolve an old id against the newly active workspace.
        noteExportDialog.noteId = "";
        if (noteExportDialog.visible && noteExportDialog.owner !== AppController.activeProfileId) {
            noteExportDialog.owner = "";
            noteExportDialog.close();
            AppController.showToast(I18n.t("notes.export.changed"));
        }
        root.closeLinkForm();
    }
    function cancelLink() {
        if (root.linkDirty) discard.ask(() => root.closeLinkForm());
        else root.closeLinkForm();
    }
    DiscardPrompt { id: discard }
    function newLink() {
        root.addingLink = true;
        address.forceActiveFocus();
    }
    function closeLinkForm() {
        root.addingLink = false;
        address.clear();
        linkTitle.clear();
        linkForm.invalid = false;
    }
    function hostName(url) {
        if (!url) return "";
        if (url.startsWith("#/wiki/")) return I18n.t("docs.wikiDomain");
        const match = /^https?:\/\/(?:[^\/?#\s]*@)?(\[[^\]]+\]|[^@\/:?#\s]+)(?::\d+)?(?:[\/?#]|$)/i.exec(url);
        return match ? match[1].toLowerCase().replace(/^www\./, "") : "";
    }
    function linkDetail(url, title) {
        // The same server can host dozens of resources. Show the path
        // without credentials, private query arguments or fragment values.
        if (!url) return "";
        const host = root.hostName(url);
        if (!host) return "";
        if (url.startsWith("#/wiki/")) return host;
        const path = url.replace(/^https?:\/\/(?:[^\/?#\s]*@)?(?:\[[^\]]+\]|[^@\/:?#\s]+)/i, "")
            .split(/[?#]/, 1)[0].replace(/\/$/, "");
        const detail = host + path;
        return title === detail || title === url ? "" : detail;
    }
    function linkAddress(text) {
        const raw = text.trim();
        const withPort = /^(?:\[[^\]]+\]|[\w.-]+):\d{1,5}(?:[\/?#]|$)/.test(raw);
        const url = !withPort && /^(?:[a-z][a-z0-9+.-]*:|#\/wiki\/)/i.test(raw) ? raw : "https://" + raw;
        return root.hostName(url) && !/[\s\\<>]/.test(url) ? url : "";
    }
    function addLink() {
        if (!root.addingLink || !root.links || linkTitle.inputMethodComposing || address.inputMethodComposing) return;
        const url = root.linkAddress(address.text);
        if (!url) {
            linkForm.invalid = true;
            address.forceActiveFocus();
            return;
        }
        if (!root.saveRef(-1, -1, linkTitle.text.trim() || root.hostName(url), "", url)) return;
        root.closeLinkForm();
        root.setFilter("");
        root.rebuildNow();
        const index = root.displayRows.findIndex(r => r.kind === "ref" && r.url === url);
        if (index >= 0) list.positionViewAtIndex(index, ListView.Contain);
        list.forceActiveFocus();
    }

    color: root.docs && !root.fullList ? Theme.surfaceNav : Theme.bg
    implicitWidth: 260

    function noteRows(needle) {
        const pinned = [], loose = [], rows = [];
        const byFolder = Object.create(null);
        const notes = AppController.noteListRows(needle);
        const hints = Source.noteHints(notes, AppController.notes);
        for (const item of notes) {
            const note = hints[item.id] ? Object.assign({}, item, { hint: hints[item.id] }) : item;
            if (note.pinned) pinned.push(note);
            else if (note.folder.length > 0) {
                if (!byFolder[note.folder]) byFolder[note.folder] = [];
                byFolder[note.folder].push(note);
            } else loose.push(note);
        }
        const byTitle = (a, b) => a.title.toLowerCase() < b.title.toLowerCase() ? -1
                                : a.title.toLowerCase() > b.title.toLowerCase() ? 1 : 0;
        const newest = (a, b) => b.created - a.created || byTitle(a, b);
        pinned.sort(byTitle);
        loose.sort(newest);
        if (pinned.length > 0) {
            rows.push({ kind: "header", label: I18n.t("notes.pinned"), count:pinned.length, icon:"star" });
            for (const n of pinned) rows.push({ kind: "note", note: n, inPinnedSection: true });
        }
        const folders = Object.keys(byFolder).sort();
        for (const f of folders) {
            rows.push({ kind: "header", label: f, folder: f, count:byFolder[f].length, icon:"folder" });
            byFolder[f].sort(newest);
            for (const n of byFolder[f]) rows.push({ kind: "note", note: n });
        }
        if (loose.length > 0) {
            rows.push({ kind: "header", label: I18n.t(folders.length ? "notes.noFolder" : "notes.other"),
                count:loose.length, loose:true });
            for (const n of loose) rows.push({ kind: "note", note: n });
        }
        if (rows.length > 0) rows[0].first = true;
        return rows;
    }

    // Only build the catalogue currently on screen. Updating a note should
    // not parse all links and snippets or walk every page.
    function buildRows() {
        const needle = root.filter.trim();
        if (root.mode !== "docs") return root.noteRows(needle);
        // Docs: the reference links, the pages, the snippets (APP-269).
        const q = needle.toLowerCase();
        const words = q.split(/\s+/).filter(w => !!w);
        const has = (...fields) => {
            if (!words.length) return true;
            const hay = fields.join(" ").toLowerCase();
            return words.every(w => hay.indexOf(w) >= 0);
        };
        const refs = [], otherRefs = [], contacts = [], snippets = [];
        let count = 0;
        for (const entry of root.catalog) {
            if (entry.kind === "ref") {
                count++;
                if (!has(entry.refTitle, entry.ref, entry.desc, entry.url, entry.source)) continue;
                const r = root._splitRef(entry.ref);
                const name = entry.refTitle || entry.ref || entry.url;
                (entry.pinned ? refs : otherRefs).push(Object.assign({}, entry, {
                    tag: r.tag, rest: r.rest, name, title: name + (r.rest.length ? " · " + r.rest : "")
                }));
            } else if (entry.kind === "contact") {
                if (!has(entry.name, entry.role, entry.channel, entry.mm)) continue;
                const name = entry.name || entry.handle;
                contacts.push(Object.assign({}, entry, {tag: "", title: name + (entry.role ? " · " + entry.role : "")}));
            } else if (entry.kind === "snippet" && has(entry.title, entry.lang, entry.tags, entry.code)) {
                const line = words.length && entry.code ? entry.code.split("\n").find(
                    l => words.some(w => l.toLowerCase().includes(w))) : "";
                snippets.push(Object.assign({}, entry, {tag: entry.lang || "txt", snippetLine: line || ""}));
            }
        }
        root.linkCount = count;
        const pages = [];
        if (root.mode === "docs") {
            const tree = root._pageTree();
            if (!root._sameRows(root.pages, tree)) root.pages = tree;
            const pageHits = needle.length ? new Set(AppController.docPagesMatching(needle)) : null;
            for (const p of tree) {
                if (pageHits && !pageHits.has(p.id) && !has(p.path)) continue;
                pages.push(Object.assign({ kind: "page", title: p.name }, p));
            }
        }
        const rows = [];
        if (refs.length > 0) {
            rows.push({ kind: "header", label: I18n.t("notes.pinned") });
            for (const r of refs) rows.push(r);
        }
        if (pages.length > 0) {
            rows.push({ kind: "header", label: I18n.t("knowledge.pages") });
            for (const p of pages) rows.push(p);
        }
        if (snippets.length > 0) {
            rows.push({ kind: "header", label: I18n.t("knowledge.snippets") });
            for (const sn of snippets) rows.push(sn);
        }
        if (otherRefs.length > 0) {
            rows.push({ kind: "header", label: I18n.t("knowledge.refs") });
            for (const r of otherRefs) rows.push(r);
        }
        if (contacts.length > 0) {
            rows.push({ kind: "header", label: I18n.t("knowledge.contacts") });
            for (const c of contacts) rows.push(c);
        }
        // The first header sits closer to the search than the others to
        // the group above them.
        if (rows.length > 0 && rows[0].kind === "header") rows[0].first = true;
        return rows;
    }

    // Rebuilt on purpose rather than as a binding. As a binding it re-ran for
    // every row the model inserted — six hundred notes created in a loop meant
    // six hundred full rebuilds — and every rebuild handed the ListView a new
    // model, which threw the reader back to the top after each 250 ms save.
    // Now model changes are coalesced into one rebuild per event-loop turn, a
    // rebuild that changes nothing is not handed to the view at all, and one
    // that does keeps the scroll position.
    property var rows: []
    property bool _rebuildQueued: false
    // The catalog and note metadata contain scalar fields. Compare those
    // fields in place instead of retaining a JSON copy of every search
    // result (including the full source of all matching snippets).
    function _sameRows(a, b) {
        if (a.length !== b.length) return false;
        function sameRow(left, right) {
            const keys = Object.keys(left);
            if (keys.length !== Object.keys(right).length) return false;
            for (const key of keys) {
                if (left[key] === right[key]) continue;
                if (key === "note" && right.note && sameRow(left.note, right.note)) continue;
                return false;
            }
            return true;
        }
        for (let i = 0; i < a.length; ++i)
            if (!sameRow(a[i], b[i])) return false;
        return true;
    }
    function rebuildNow() {
        root._rebuildQueued = false;
        if (filterTimer) filterTimer.stop();
        // The task search has its own worker. Don't scan and sort the
        // whole notebook for every query while its rows are hidden.
        if (root.taskScope && !root.docs) return;
        const next = root.buildRows();
        if (root._sameRows(root.rows, next)) return;
        const y = list.contentY;
        const selected = root.docs ? root.displayRows[list.currentIndex] : null;
        const selectedId = selected && selected.kind === "page" ? selected.id : "";
        root.rows = next;
        if (selectedId) list.currentIndex = root.displayRows.findIndex(r => r.id === selectedId);
        else if (selected && selected.catalogKey)
            list.currentIndex = root.displayRows.findIndex(r => r.catalogKey === selected.catalogKey);
        list.contentY = Math.max(0, Math.min(y, list.contentHeight - list.height));
    }
    function scheduleRebuild() {
        if (root._rebuildQueued) return;
        root._rebuildQueued = true;
        if (root.workspaceVisible) Qt.callLater(root._runQueuedRebuild);
    }
    // Hold model notifications while away. Commands may still consume
    // the queued change synchronously before the next paint.
    onWorkspaceVisibleChanged: if (root.workspaceVisible) root._runQueuedRebuild()
    function _runQueuedRebuild() {
        // Enter may have consumed this request synchronously. A later
        // query with its own debounce must keep its delay as well.
        if (root._rebuildQueued && root.workspaceVisible && !filterTimer.running) root.rebuildNow();
    }
    // Refresh task notes independently. Ordinary note edits and the
    // running timer must not trigger full-text searches through task logs.
    property bool taskSearchBusy: false
    property string pendingTaskKey: ""
    function refreshTaskNotes(clear) {
        taskSearchTimer.stop();
        taskSearch.cancel();
        root.taskSearchBusy = false;
        if (clear || !root.taskNotesActive) {
            root.pendingTaskKey = "";
            root.taskRows = [];
            root.taskNoteCount = 0;
        }
        if (!root.taskNotesActive) return;
        root.taskSearchBusy = true;
        taskSearchTimer.restart();
    }
    Timer {
        id: taskSearchTimer
        interval: root.filter.trim().length ? 90 : 0
        onTriggered: taskSearch.search(AppController.tasks, AppController.activeProfileId, root.filter, root._countOnly)
    }
    TaskNoteSearch {
        id: taskSearch
        onReady: (hits, count) => {
            root.taskSearchBusy = false;
            if (!root.taskNotesActive) return;
            root.taskNoteCount = count;
            const previousOffset = list.contentY - list.originY;
            const preserveScroll = root.taskScope && root.taskRows.length > 0;
            root.taskRows = hits;
            if (preserveScroll) {
                list.forceLayout();
                list.contentY = list.originY + Math.max(0, Math.min(previousOffset, list.contentHeight - list.height));
            }
            const removedAt = root.afterTaskRemoval;
            if (removedAt >= 0) {
                root.afterTaskRemoval = -1;
                if (hits.length) {
                    const i = Math.min(removedAt, hits.length - 1);
                    root.showTaskNote(hits[i], false);
                    list.positionViewAtIndex(i, ListView.Contain);
                } else {
                    root.clearTaskSelection();
                    // Keep the user's place. A second Delete must not hit
                    // the notebook below, and Ctrl+Z must undo the deletion
                    // instead of editing the text in the search field.
                    if (root.taskScope) scopeBack.forceActiveFocus(Qt.TabFocusReason);
                    else if (clearButton.visible) clearButton.forceActiveFocus(Qt.TabFocusReason);
                    else root.focusFilter();
                }
            } else if (root.reader) {
                const shown = hits.find(row => root.sameTask(row, root.reader.hit));
                if (shown) root.reader.refresh(shown);
                else if (!root.reader.buffer.editor.activeFocus && !root.reader.buffer.dirty) {
                    // Searching from the list should never leave a destructive
                    // action for a different result. Typing in the document
                    // itself can remove the match: leave that editor alone.
                    if ((root.taskScope && filterField.activeFocus) || !root.taskStillHere(root.reader.hit))
                        root.clearTaskSelection();
                }
            }
            if (root.taskScope && !root.taskCursor && hits.length) root.showTaskNote(hits[0], false);
            const action = root.pendingTaskKey;
            root.pendingTaskKey = "";
            if (action && (filterField.activeFocus || (root.taskScope && list.activeFocus))) {
                if (action === "open") root._openFirstHit();
                else if (action === "next") root.step(1);
                else root.enterResults(action === "last");
            }
        }
    }
    // A real query already includes task previews in the ordinary list.
    // Otherwise only build them while browsing the dedicated group.
    onTaskScopeChanged: if (!root.filter.trim()) root.refreshTaskNotes(true)
    onTaskNotesActiveChanged: {
        if (!root.taskNotesActive) root.leaveTaskNotes(false);
        root.refreshTaskNotes(true);
    }
    Connections {
        target: AppController
        function onActiveNoteChanged() { root.leaveTaskNotes(false); }
        function onActiveProfileChanged() {
            root.leaveTaskNotes(false);
            root._reclaim = false;
            root.refreshTaskNotes(true);
        }
    }
    Connections {
        target: AppController.tasks
        enabled: root.taskNotesActive
        function onRowsInserted() { root.refreshTaskNotes(false); }
        function onRowsRemoved() { root.refreshTaskNotes(false); }
        function onModelReset() { root.refreshTaskNotes(true); }
        function onDataChanged(top: var, bottom: var, roles: var) {
            if (!roles.length || roles.includes(AppController.tasks.roleOf("local"))
                || roles.includes(AppController.tasks.roleOf("title")) || roles.includes(AppController.tasks.roleOf("archived")))
                root.refreshTaskNotes(false);
        }
    }
    function clearTaskSelection() {
        if (!root.taskCursor) return;
        if (root.reader) root.reader.flush();
        root._reclaim = false;
        root.taskCursor = "";
    }
    function leaveTaskNotes(focus = true) {
        root.clearTaskSelection();
        root.afterTaskRemoval = -1;
        if (!root.taskScope) return;
        root.taskScope = false;
        if (root.filter === root.previousQuery) root.rebuildNow();
        else root.setFilter(root.previousQuery);
        root.previousQuery = "";
        if (focus && root.visible) root.focusList();
    }
    function toggleTaskNotes() {
        if (root.taskScope) { root.leaveTaskNotes(); return; }
        root.previousQuery = root.filter;
        root.taskScope = true;
        const row = root.taskRows.find(r => r.id === root.taskCursor) || root.taskRows[0];
        if (row) root.showTaskNote(row, false);
        root.focusList();
    }
    function taskEdit(row) {
        return {provider: row.provider, url: row.url, externalKey: row.externalKey};
    }
    function sameTask(a, b) {
        return !!a && !!b && a.profile === b.profile && a.id === b.id && a.provider === b.provider
            && a.url === b.url && a.externalKey === b.externalKey;
    }
    function taskStillHere(row, allowEmpty = false) {
        if (!row || row.profile !== AppController.activeProfileId || root.docs) return false;
        const task = AppController.taskById(row.id);
        return row.id === task.id && row.provider === task.externalProvider && row.url === task.externalUrl
            && row.externalKey === task.externalKey && (allowEmpty || !!AppController.taskLocalNotes(row.id).trim());
    }
    function currentTaskNote(row, allowEmpty = false) {
        if (root.taskStillHere(row, allowEmpty)) return true;
        if (!row || row.profile !== AppController.activeProfileId || root.docs) return false;
        root.refreshTaskNotes(true);
        AppController.showToast(I18n.t("notes.taskNoteChanged"));
        return false;
    }
    function showTaskNote(row, edit) {
        if (!root.currentTaskNote(row)) return;
        root.taskCursor = row.id;
        root.taskNoteSelected(row, edit);
    }
    function openTaskNote(row) {
        if (root.reader && !root.reader.flush()) return;
        if (!root.currentTaskNote(row, true)) return;
        root._reclaim = true;
        root.taskNoteRequested(row);
    }
    function copyTaskNote(row) {
        if (!root.currentTaskNote(row)) return;
        AppController.copyToClipboard(AppController.taskLocalNotes(row.id));
        AppController.showToast(I18n.t("notes.taskNoteCopied"));
    }
    // When the next row slides under the pointer, a double click on the
    // trash can must not erase a second note.
    Timer {
        id: trashRepeat
        readonly property var hints: Qt.styleHints
        interval: hints.mouseDoubleClickInterval
    }
    readonly property bool canClickTrash: root.afterTaskRemoval < 0 && !trashRepeat.running
    // Let the reader skim another note without stealing the current
    // selection, scroll position or unfinished edit. One popup per list.
    QQC.ToolTip {
        id: taskPeek
        objectName: "task-note-peek"
        property Item origin: null
        property string task: ""
        parent: origin || root
        visible: !!origin && origin.visible && root.visible && !list.moving
        delay: 0
        margins: Theme.spSm
        padding: Theme.spMd
        width: Math.min(Theme.px(370), Math.max(root.width, Theme.px(240)))
        x: parent ? parent.width + Theme.spSm : 0
        y: parent ? (parent.height - height) / 2 : 0
        onClosed: if (!origin) { text = ""; task = ""; }
        contentItem: ColumnLayout {
            spacing: Theme.spSm
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: taskPeek.text
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
                maximumLineCount: 6
                elide: Text.ElideRight
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: taskPeek.task
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
        background: Rectangle {
            radius: Theme.radiusMd
            color: Theme.panel2
            border.color: Theme.borderStrong
        }
    }
    function removeTaskNote(row, expected, quick = false) {
        if (root.afterTaskRemoval >= 0 || (quick && !root.canClickTrash)) return;
        const selected = root.reader && root.sameTask(root.reader.hit, row);
        if ((!selected && !quick) || !root.currentTaskNote(row)) return;
        // A fresh worker result must own the visible row. An edit in a
        // different open note must never be copied over this task's text.
        const at = root.taskRows.findIndex(r => root.sameTask(r, row));
        if (quick && !selected && (at < 0 || root.taskSearchBusy)) return;
        if (root.reader && !root.reader.flush()) return;
        const edit = root.taskEdit(row);
        edit.beforeNotes = quick ? (selected ? root.reader.buffer.savedText : AppController.taskLocalNotes(row.id)) : expected;
        edit.notes = "";
        edit.removeNotes = true;
        const result = AppController.saveTaskDocumentText(row.profile, row.id, edit);
        if (!result.saved) {
            AppController.showToast(I18n.t("notes.taskNoteStale"));
            root.refreshTaskNotes(false);
            return;
        }
        trashRepeat.restart();
        if (selected) {
            root.afterTaskRemoval = Math.max(0, at);
            if (!root.visible) root.taskListRequested();
            list.forceActiveFocus(Qt.OtherFocusReason);
        } else if (root.reader) list.forceActiveFocus(Qt.OtherFocusReason);
        else if (clearButton.visible) clearButton.forceActiveFocus(Qt.TabFocusReason);
        root.refreshTaskNotes(false);
    }
    function taskBack() {
        if (root.filter.length) {
            root.setFilter("");
            if (!root.taskScope) root.clearTaskSelection();
        } else root.leaveTaskNotes();
    }

    // Collapse bursts while filtering large libraries. Enter and arrows
    // flush the pending search immediately, even before the next frame.
    Timer { id: filterTimer; interval: 90; onTriggered: root.rebuildNow() }
    onFilterChanged: {
        if (!root.taskScope && !root.filter.trim()) root.clearTaskSelection();
        root.refreshTaskNotes(true);
        if (filterField && filterField.activeFocus && root.filter.length &&
                (root.docs ? AppController.docPages : AppController.notes).rowCount() >= 250) {
            root._rebuildQueued = true;
            filterTimer.restart();
        } else root.rebuildNow();
    }
    Component.onCompleted: root.loadMode()
    Connections {
        target: I18n
        function onLangChanged() { root.rebuildNow() }
    }

    // The filter, set from outside: a #tag clicked in a note lists the notes
    // carrying it.
    function setFilter(text) {
        filterField.text = text;
        root.filter = text;
        if (filterTimer.running) root.rebuildNow();
    }
    // F2: the rename dialog for the open note, wherever the focus is.
    function renameActive() {
        const m = AppController.notes;
        const row = m.indexOfId(AppController.activeNoteId);
        if (row < 0) return;
        const idx = m.index(row, 0);
        root.renameNote(AppController.activeNoteId, String(m.data(idx, m.roleOf("title")) || ""),
                        String(m.data(idx, m.roleOf("folder")) || ""));
    }
    function renameNote(id, title, folder) {
        if (!root._renamePopup) root._renamePopup = root._renamePopupFactory.createObject(root);
        root._renamePopup.openFor(id, title, folder);
    }
    function renameFolder(folder) {
        if (!root._folderPopup) root._folderPopup = root._folderPopupFactory.createObject(root);
        root._folderPopup.openFor(folder);
    }
    // F2 over a doc page renames the page, not the note behind it
    // (IDIOT-KNOW-4).
    function renamePage(id) {
        const m = AppController.docPages;
        const row = m.indexOfId(id);
        if (row < 0) return;
        if (!root._pageRenamePopup) root._pageRenamePopup = root._pageRenamePopupFactory.createObject(root);
        root._pageRenamePopup.openFor(id, String(m.data(m.index(row, 0), m.roleOf("title")) || ""));
    }
    function takeFocus() { list.forceActiveFocus(); }
    readonly property bool listFocused: list.activeFocus
    // Build the action list on the first click or Menu key. The delegate
    // owns it, so a row leaving the model also retires its open actions.
    function menuFor(row) {
        if (!row.menu) row.menu = row.menuComponent.createObject(row);
        return row.menu;
    }
    function openCursorMenu() {
        if (!root.visible) return;
        // In Docs, arrows select without opening. Keep this explicit choice
        // when the menu shortcut comes from the keymap instead of Shift+F10.
        if (root._rebuildQueued) root.rebuildNow();
        const selected = root.docs && list.activeFocus ? list.currentItem as Loader : null;
        const row = selected ? selected.item : root._activeRowItem();
        if (!row || !row.openMenu) return;
        list.forceActiveFocus(Qt.OtherFocusReason);
        row.openMenu();
    }
    // Arrow keys move the ring in Docs without opening the page. A key
    // issued here must act on that row, never the document behind it.
    function listTarget() {
        if (root._rebuildQueued || root.taskCursor || root.taskScope || root.afterTaskRemoval >= 0) return null;
        if (root.docs) {
            const row = root.displayRows[list.currentIndex];
            if (!row || row.kind !== root.docTab) return null;
            if (row.kind === "page") return AppController.docPages.indexOfId(row.id) >= 0 ? {kind: "page", id: row.id} : null;
            return root.catalogItem(row.catalogKey);
        }
        const id = AppController.activeNoteId;
        if (id && AppController.notes.indexOfId(id) >= 0 && root.displayRows.some(row => row.kind === "note" && row.note.id === id))
            return {kind: "note", id};
        return null;
    }
    function renameFromList() {
        if (!list.activeFocus) return false;
        const target = root.listTarget();
        if (target && target.kind === "page") root.renamePage(target.id);
        else if (target && target.kind === "note") root.renameActive();
        else if (target) root.editItem(target.kind, target);
        return true;
    }
    function taskRowSelected() {
        return !!root.taskCursor && !!root.reader && root.afterTaskRemoval < 0
            && root.taskRows.some(row => root.sameTask(row, root.reader.hit));
    }
    function deleteTargetKind() {
        if (root.taskRowSelected()) return "taskNote";
        const target = root.listTarget();
        return target ? target.kind : "";
    }
    // Deletes it; the list keeps the keyboard on the row that takes its place.
    function deleteCurrent() {
        if (root.taskCursor && root.reader) {
            if (root.taskRowSelected() && root.reader.flush())
                root.removeTaskNote(root.reader.hit, root.reader.buffer.savedText);
            return;
        }
        const target = root.listTarget();
        if (!target) return;
        if (target.kind === "page") {
            root.askRemovePage(target.id);
            return;
        }
        if (target.catalogKey) {
            const at = list.currentIndex;
            root.deleteItem(target);
            root.rebuildNow();
            list.currentIndex = Math.min(at, root.displayRows.length - 1);
            if (list.currentIndex >= 0 && root.displayRows[list.currentIndex].kind === "header")
                list.currentIndex = root.displayRows.findIndex(r => r.kind !== "header");
            if (list.currentIndex >= 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
            return;
        }
        root._reclaim = true;
        AppController.deleteNote(target.id);
        Qt.callLater(root.reclaimFocus);
    }
    function askRemovePage(id: string) {
        if (!id || removeBranch.visible) return;
        const model = AppController.docPages;
        const ids = model.subtreeIds(id);
        if (ids.length === 0) return;
        if (ids.length === 1) {
            root.removePage(id);
            return;
        }
        removeBranch.profile = AppController.activeProfileId;
        removeBranch.pageId = id;
        removeBranch.name = String(model.data(model.index(model.indexOfId(id), 0), model.roleOf("title")) || "");
        removeBranch.affected = ids.slice();
        removeBranch.open();
    }
    function removePage(id: string) {
        root._reclaim = true;
        AppController.deleteDocPage(id);
        Qt.callLater(root.reclaimFocus);
    }
    // Set when a row's own action (delete) took the row the keyboard was
    // on: the list keeps the keyboard, whoever asks for it next.
    property bool _reclaim: false
    function reclaimFocus() {
        if (!root._reclaim) return false;
        root._reclaim = false;
        if (!root.visible) return false;
        root.focusList();
        return true;
    }
    function focusFilter() {
        if (root.firstLink) { address.forceActiveFocus(); return; }
        filterField.forceActiveFocus();
        filterField.selectAll();
    }
    // Esc in the editor lands here, on the open note's row, so ↑/↓ walk the
    // notes from where the reader was.
    function focusList() {
        list.forceActiveFocus(Qt.OtherFocusReason);
        root._activeRowItem();
    }

    function openDocRow(r) {
        if (!r) return;
        if (r.kind === "page") root.pageActivated(r.id);
        else if (r.kind === "ref") root.refActivated(r.url);
        else if (r.kind === "snippet") root.itemShown(r);
        else if (r.kind === "contact") root.contactActivated(r.handle);
    }
    function openSelected() {
        if (root._rebuildQueued) root.rebuildNow();
        if (!root.docs) {
            const hit = root.taskCursor && root.taskRows.find(r => r.id === root.taskCursor);
            if (hit) { root.showTaskNote(hit, true); return; }
            if (root.taskScope) { root._openFirstHit(); return; }
            const row = root.rows.find(r => r.kind === "note" && r.note.id === AppController.activeNoteId);
            if (row) root.openNoteHit(row.note);
            else root._openFirstHit();
            return;
        }
        const selected = root.displayRows[list.currentIndex];
        if (selected && selected.kind !== "header") root.openDocRow(selected);
        else root._openFirstHit();
    }

    // The ids on screen, in order, so a caller can step through them.
    function visibleIds() {
        if (root.taskScope) return [];
        if (root._rebuildQueued) root.rebuildNow();
        const out = [];
        for (let i = 0; i < root.rows.length; i++)
            if (root.rows[i].kind === "note") out.push(root.rows[i].note.id);
        return out;
    }

    // The list row of the open note, scrolled into view — the keyboard's
    // way into that row's menu.
    function _activeRowItem() {
        if (root._rebuildQueued) root.rebuildNow();
        if (root.docs) {
            const at = root.displayRows.findIndex(r => r.kind === "page" ? r.id === root.openPageId
                                                 : r.kind === "snippet" && root.shownKey === "snippet:" + r.idx);
            if (at >= 0) list.currentIndex = at;
            else if (list.currentIndex < 0 || !root.displayRows[list.currentIndex]
                     || root.displayRows[list.currentIndex].kind === "header")
                list.currentIndex = root.displayRows.findIndex(r => r.kind !== "header");
            if (list.currentIndex < 0) return null;
            list.positionViewAtIndex(list.currentIndex, ListView.Contain);
            const loader = list.currentItem as Loader;
            return loader ? loader.item : null;
        }
        for (let i = 0; i < root.displayRows.length; i++) {
            const r = root.displayRows[i];
            if (root.taskCursor ? r.kind !== "taskNote" || r.id !== root.taskCursor
                                : r.kind !== "note" || r.note.id !== AppController.activeNoteId) continue;
            list.positionViewAtIndex(i, ListView.Contain);
            const loader = list.itemAtIndex(i) as Loader;
            return loader ? loader.item : null;
        }
        return null;
    }

    function openNoteHit(note) {
        root.clearTaskSelection();
        if (note.id !== AppController.activeNoteId || root.openPageId.length > 0) root.noteActivated(note.id);
        if (root.filter.trim().length && note.offset !== undefined)
            root.noteMatchActivated(note.id, note.offset);
        else root.editRequested();
    }
    function _openFirstHit() {
        if (root._rebuildQueued) root.rebuildNow();
        if (root.docs) {
            root.openDocRow(root.displayRows.find(r => r.kind !== "header"));
            return;
        }
        const q = root.filter.trim().toLowerCase();
        const exact = root.rows.find(r => r.kind === "note" && r.note.title.toLowerCase() === q);
        if (!root.taskScope && exact) { root.openNoteHit(exact.note); return; }
        if (root.draftMatches && q) { root.openQuickDraft(); return; }
        if ((q || root.taskScope) && root.taskSearchBusy && (filterField.activeFocus || (root.taskScope && list.activeFocus))) {
            root.pendingTaskKey = "open";
            return;
        }
        if (root.tasksExpanded) { root.showTaskNote(root.taskRows[0], true); return; }
        const match = root.rows.find(r => r.kind === "note");
        if (match) root.openNoteHit(match.note);
    }
    function enterResults(last, skipDraft = false) {
        if (root._rebuildQueued) root.rebuildNow();
        if (!skipDraft && root.draftMatches && (!last || !root.displayRows.length)) {
            draftAction.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        if (!root._countOnly && root.taskSearchBusy && filterField.activeFocus) { root.pendingTaskKey = last ? "last" : "first"; return; }
        if (!root.displayRows.length) return;
        const i = last ? root.displayRows.length - 1 : root.displayRows.findIndex(r => r.kind !== "header");
        const row = root.displayRows[i];
        if (!row) return;
        if (row.kind === "note") {
            root.clearTaskSelection();
            root.noteActivated(row.note.id);
        }
        if (row.kind === "taskNote") root.showTaskNote(row, false);
        list.currentIndex = i;
        list.forceActiveFocus(Qt.TabFocusReason);
        list.positionViewAtIndex(i, ListView.Contain);
    }

    // The keys to the notes either side of the open one, drawn beside them
    // while NotesView says Alt is held (dogfood 2026-10-30).
    property bool stepHints: false
    readonly property var _stepNeighbours: {
        if (!root.stepHints) return ({ prev: "", next: "" });
        const ids = root.visibleIds();
        const at = ids.indexOf(AppController.activeNoteId);
        if (at < 0) return ({ prev: "", next: ids.length > 0 ? ids[0] : "" });
        return ({ prev: at > 0 ? ids[at - 1] : "", next: at + 1 < ids.length ? ids[at + 1] : "" });
    }

    // Open the note `delta` places from the open one. Headers are skipped
    // because they are not somewhere the selection can land.
    function step(delta, notesOnly) {
        if (root.docs || root.taskScope || (root.tasksExpanded && !notesOnly)) {
            if (root._rebuildQueued) root.rebuildNow();
            if (delta === 0) return;
            if (root.taskScope && root.taskSearchBusy && !root.taskRows.length && list.activeFocus) {
                root.pendingTaskKey = delta > 0 ? "next" : "first";
                return;
            }
            const at = root.docs ? list.currentIndex : root.displayRows.findIndex(r =>
                root.taskCursor ? r.kind === "taskNote" && r.id === root.taskCursor
                                : r.kind === "note" && r.note.id === AppController.activeNoteId);
            let i = at < 0 ? (delta < 0 ? root.displayRows.length - 1 : 0) : at + delta;
            while (root.displayRows[i] && root.displayRows[i].kind === "header") i += delta;
            const row = root.displayRows[i];
            if (!row) return;
            if (row.kind === "taskNote") root.showTaskNote(row, false);
            if (row.kind === "note") {
                root.clearTaskSelection();
                root.noteActivated(row.note.id);
            }
            list.currentIndex = i;
            list.positionViewAtIndex(i, ListView.Contain);
            return;
        }
        const ids = root.visibleIds();
        if (ids.length === 0) return;
        const at = ids.indexOf(AppController.activeNoteId);
        const next = at < 0 ? 0 : Math.max(0, Math.min(ids.length - 1, at + delta));
        root.noteActivated(ids[next]);
    }

    Connections {
        target: AppController
        function onDocsStateChanged() {
            if (root.mode !== "docs") return;
            root.catalog = DocsCatalog.rows(AppController.docsState);
            root.scheduleRebuild();
        }
    }
    Connections {
        target: AppController.docPages
        enabled: root.docs
        function onRowsInserted() { root.scheduleRebuild() }
        function onRowsRemoved()  { root.scheduleRebuild() }
        function onDataChanged()  { root.scheduleRebuild() }
        function onModelReset()   { root.scheduleRebuild() }
    }
    // The labels in notes (APP-320), as chips that filter by the tag: read
    // a moment after the notes change, never from the row build.
    property int _tagRev: 0
    readonly property bool _showTags: root.visible && !root.docs && !root.taskScope
    readonly property var tagChips: root._showTags && root._tagRev >= 0
        ? AppController.noteTagCounts().slice(0, 12) : []
    Timer { id: tagTimer; interval: 400; onTriggered: root._tagRev++ }
    Connections {
        target: AppController.notes
        enabled: root._showTags
        function onRowsInserted() { tagTimer.restart() }
        function onRowsRemoved() { tagTimer.restart() }
        function onDataChanged() { tagTimer.restart() }
        function onModelReset() {
            // A new profile must never display the previous team's tags
            // during the ordinary edit debounce.
            tagTimer.stop();
            root._tagRev++;
        }
    }
    Connections {
        target: AppController
        enabled: root._showTags
        function onNotesStateChanged() { tagTimer.restart() }
    }
    Connections {
        target: AppController.notes
        enabled: !root.docs
        function onRowsInserted() { root.scheduleRebuild() }
        function onRowsRemoved()  { root.scheduleRebuild() }
        function onDataChanged(top: var, bottom: var, roles: var) {
            if (!root.filter && roles && roles.length === 2
                    && roles[0] === AppController.notes.roleOf("updated")
                    && roles[1] === AppController.notes.roleOf("excerpt")) return;
            root.scheduleRebuild();
        }
        function onModelReset()   { root.scheduleRebuild() }
    }
    Rectangle {
        visible: !root.fullList
        anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
        width: 1; color: Theme.border
    }

    readonly property bool compact: root.height < Theme.px(500) || root.width < Theme.px(230)
    readonly property bool previews: !root.docs && !Style.quiet && !root.compact
    readonly property int excerptRole: AppController.notes.roleOf("excerpt")
    readonly property int idRole: AppController.notes.roleOf("id")
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.fullList && !root.compact ? Theme.px(22) : Theme.spLg
        anchors.topMargin: root.compact ? Theme.spLg : Theme.px(16)
        spacing: Theme.spMd

        Rectangle {
            visible: !root.docs && root.taskScope
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            Layout.bottomMargin: root.compact ? 0 : Theme.spSm
            implicitHeight: Math.max(Theme.px(32), scopeTitle.implicitHeight)
            radius: Theme.radiusMd
            color: scopeBack.hovered ? Theme.panel2 : "transparent"
            RowLayout {
                anchors.fill: parent
                spacing: Theme.spSm
                Icon { name: "arrow-left"; size: Theme.fsLg; color: scopeBack.hovered ? Theme.accentStrong : Theme.textMuted }
                Text {
                    id: scopeTitle
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: I18n.t("notes.taskNotes")
                    font.family: Theme.fontDisplay
                    font.pixelSize: root.compact ? Theme.fsMd : Theme.fsLg
                    font.weight: Theme.fwHeading
                    color: Theme.text
                    wrapMode: Text.Wrap
                }
                Text {
                    Layout.rightMargin: Theme.spSm
                    text: root.taskSearchBusy ? "" : String(root.taskRows.length)
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            ClickArea {
                id: scopeBack
                objectName: root.taskScope ? "task-notes-toggle" : ""
                label: I18n.t("notes.allNotes")
                onActivated: root.leaveTaskNotes()
                Keys.onDownPressed: root.focusFilter()
                Keys.onEscapePressed: root.taskBack()
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: !root.docs && !root.taskScope
            spacing: Theme.spSm
            Layout.topMargin: Theme.spXs
            Layout.bottomMargin: root.compact ? 0 : Theme.spSm
            Text {
                id: noteListTitle
                objectName: "knowledge-title"
                visible: parent.width >= implicitWidth + importButton.implicitWidth + newButton.implicitWidth + 2 * parent.spacing
                textFormat: Text.PlainText
                text: I18n.t(root.docs ? "siderail.docs" : "siderail.notes")
                color: Theme.text
                font.family: Theme.fontDisplay
                font.pixelSize: root.compact ? Theme.fsLg : Theme.fsXl
                font.weight: Theme.fwHeading
                Layout.fillWidth: true
            }
            Item { visible: !noteListTitle.visible; Layout.fillWidth: true }
            // A table from a file or the clipboard, text as a
            // note, a Markdown folder (dogfood 2026-10-23 #9, Import.dc.html).
            Rectangle {
                id: importButton
                objectName: "notes-import"
                visible: !root.docs
                readonly property bool iconOnly: root.width < Theme.px(222)
                implicitWidth: iconOnly ? Theme.px(32) : importMenuLabel.implicitWidth + 2 * Theme.spMd
                implicitHeight: Theme.px(32)
                radius: Theme.radiusSm
                color: importMenuCA.hovered || importMenu.opened ? Theme.panel3 : "transparent"
                border.color: importMenuCA.hovered || importMenu.opened ? Theme.border : "transparent"
                border.width: 1
                Row {
                    id: importMenuLabel
                    anchors.centerIn: parent
                    spacing: Theme.spXs
                    Text {
                        visible: !importButton.iconOnly
                        textFormat: Text.PlainText
                        text: I18n.t("notes.import")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: importButton.iconOnly ? "arrow-down" : "chevron-down"
                        size: Theme.px(importButton.iconOnly ? 17 : 13)
                        color: Theme.textDim
                    }
                }
                ClickArea {
                    id: importMenuCA
                    objectName: "notes-import-open"
                    label: I18n.t("notes.import")
                    onActivated: importMenu.popup(importMenuCA, 0, importMenuCA.height)
                }
                AppMenu {
                    id: importMenu
                    objectName: "notes-import-menu"
                    AppMenuHeader { text: I18n.t("notes.import.tables") }
                    AppMenuItem {
                        objectName: "notes-import-file"
                        text: I18n.t("notes.import.fromFile") + "  " + I18n.t("notes.import.fromFileHint")
                        onTriggered: root.tableImportRequested("file")
                    }
                    AppMenuItem {
                        objectName: "notes-import-clipboard"
                        text: I18n.t("notes.import.fromClipboard")
                        onTriggered: root.tableImportRequested("clipboard")
                    }
                    AppMenuSeparator {}
                    AppMenuHeader { text: I18n.t("notes.import.text") }
                    AppMenuItem {
                        objectName: "notes-import-log"
                        text: I18n.t("notes.import.log")
                        onTriggered: root.tableImportRequested("log")
                    }
                    AppMenuItem {
                        objectName: "notes-import-text"
                        text: I18n.t("notes.import.asText")
                        onTriggered: root.tableImportRequested("text")
                    }
                    AppMenuItem {
                        objectName: "notes-import-folder"
                        text: I18n.t("notes.import.folder")
                        onTriggered: root.importRequested()
                    }
                }
            }
            Rectangle {
                id: newButton
                objectName: "note-new"
                implicitWidth: Theme.px(32)
                implicitHeight: Theme.px(32)
                radius: Theme.radiusSm
                color: newMA.hovered ? Theme.accentSoft : Style.quiet ? "transparent" : Theme.workFill
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                border.color: newMA.hovered ? Theme.accent : Style.quiet ? Theme.border : Theme.workEdge
                border.width: 1
                Icon {
                    anchors.centerIn: parent
                    name: "plus"
                    size: Theme.px(17)
                    color: Theme.accentStrong
                }
                ClickArea {
                    id: newMA
                    objectName: "notes-new"
                    label: I18n.t("notes.newNote")
                    shortcutId: "notes.new"
                    onActivated: root.newNoteRequested()
                }
            }
        }

        PillButton {
            objectName: "knowledge-new-snippet"
            visible: root.docs && root.docTab === "snippet"
            text: I18n.t("knowledge.snippet.new")
            onClicked: root.editItem("snippet", ({ idx: -1 }))
        }
        PillButton {
            objectName: "knowledge-new-contact"
            visible: root.docs && root.docTab === "contact"
            text: I18n.t("knowledge.contact.new")
            onClicked: root.editItem("contact", ({ idx: -1 }))
        }

        Rectangle {
            id: linkForm
            objectName: "docs-link-form"
            visible: root.docs && root.docTab === "ref" && root.addingLink
            property bool invalid: false
            readonly property int inset: root.compact ? Theme.spLg : Theme.sp2xl
            Layout.fillWidth: true
            implicitHeight: linkFields.implicitHeight + 2 * linkForm.inset
            color: Theme.surfaceCard
            radius: Theme.radiusMd
            border.color: Theme.workEdge
            Keys.onShortcutOverride: e => {
                if (e.key === Qt.Key_Escape && !address.inputMethodComposing && !linkTitle.inputMethodComposing)
                    e.accepted = true;
            }
            Keys.onEscapePressed: e => {
                e.accepted = !address.inputMethodComposing && !linkTitle.inputMethodComposing;
                if (e.accepted && !e.isAutoRepeat) root.cancelLink();
            }
            ColumnLayout {
                id: linkFields
                anchors.fill: parent
                anchors.margins: linkForm.inset
                spacing: root.compact ? Theme.spMd : Theme.spLg
                GridLayout {
                    Layout.fillWidth: true
                    columns: linkForm.width < Theme.px(540) ? 1 : 2
                    columnSpacing: Theme.spXl
                    rowSpacing: Theme.spMd
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 13
                        FieldLabel { text: I18n.t("md.link.address") }
                        DesktopField {
                            id: address
                            objectName: "docs-link-address"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Accessible.name: I18n.t("md.link.address")
                            placeholderText: "https://…"
                            placeholderTextColor: Theme.textMuted
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            padding: Theme.spMd
                            background: FieldFrame {
                                border.color: linkForm.invalid ? Theme.danger : focused ? Theme.focusRing : Theme.fieldBorder
                            }
                            onTextChanged: linkForm.invalid = false
                            onAccepted: root.addLink()
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 10
                        FieldLabel { text: I18n.t("docs.linkName") }
                        DesktopField {
                            id: linkTitle
                            objectName: "docs-link-title"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Accessible.name: I18n.t("docs.linkName")
                            placeholderText: I18n.t("docs.linkNamePlaceholder")
                            placeholderTextColor: Theme.textMuted
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            padding: Theme.spMd
                            background: FieldFrame {}
                            onAccepted: root.addLink()
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        objectName: "docs-link-error"
                        Layout.fillWidth: true
                        text: linkForm.invalid ? I18n.t("docs.addressError") : ""
                        wrapMode: Text.Wrap
                        color: Theme.danger
                        font.pixelSize: Theme.fsSm
                    }
                    PillButton { objectName: "docs-link-cancel"; text: I18n.t("common.cancel"); onClicked: root.cancelLink() }
                    PillButton {
                        objectName: "docs-link-save"
                        text: I18n.t(linkForm.width >= Theme.px(420) ? "docs.saveLink" : "common.save")
                        primary: true
                        onClicked: root.addLink()
                    }
                }
            }
        }

        DesktopField {
            id: filterField
            visible: !root.firstLink
            objectName: "note-filter"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.maximumWidth: root.fullList ? Theme.px(438) : Infinity
            Layout.bottomMargin: root.docs ? Theme.spSm : 0
            Accessible.name: placeholderText
            placeholderText: root.links ? I18n.t("docs.linkSearch")
                           : root.docs ? I18n.t(root.docTab === "page" ? "docs.pageSearch" : "knowledge.docs.filter")
                            : root.taskScope ? I18n.t("notes.taskFilter")
                            : I18n.t(Style.quiet ? "notes.filter.short" : "notes.filter")
            placeholderTextColor: Theme.textMuted
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            leftPadding: searchGlyph.visible ? searchGlyph.width + 2 * Theme.spMd : Theme.spSm
            rightPadding: clearButton.visible ? clearButton.width + Theme.spLg : Theme.spMd
            Icon {
                id: searchGlyph
                visible: filterField.width >= Theme.px(150)
                anchors.left: parent.left
                anchors.leftMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                color: Theme.textMuted
                size: Theme.fsMd
            }
            IconButton {
                id: clearButton
                objectName: "note-filter-clear"
                visible: filterField.text.length > 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: Theme.spSm
                restColor: "transparent"
                glyph: "×"
                label: I18n.t("docs.a11y.clearSearch")
                onActivated: {
                    root.setFilter("");
                    filterField.forceActiveFocus();
                }
            }
            background: Item {
                implicitHeight: Theme.px(root.compact ? 32 : 36)
                FieldFrame {
                    anchors.fill: parent
                    visible: !Style.quiet || root.docs
                    control: filterField
                    color: Theme.panel2
                    border.color: focused ? Theme.focusRing : Theme.border
                }
                Rectangle {
                    visible: Style.quiet && !root.docs
                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    height: 1
                    color: filterField.activeFocus ? Theme.accent : Theme.border
                }
            }
            onTextChanged: root.filter = text
            // Esc clears, then goes back to the note; Return opens the first
            // hit to write in, ↓ walks the hits (IDIOT-KNOW-7).
            Keys.onEscapePressed: (event) => {
                if (filterField.inputMethodComposing) { event.accepted = false; return; }
                if (root.taskScope || root.taskCursor) root.taskBack();
                else if (filterField.text.length > 0) root.setFilter("");
                else root.documentRequested();
                event.accepted = true;
            }
            Keys.onShortcutOverride: event => {
                if (!filterField.inputMethodComposing && [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Down, Qt.Key_Up, Qt.Key_Escape].includes(event.key)
                        && !(event.modifiers & ~Qt.KeypadModifier)) event.accepted = true;
            }
            Keys.onReturnPressed: (event) => {
                event.accepted = !filterField.inputMethodComposing;
                if (event.accepted) root._openFirstHit();
            }
            Keys.onEnterPressed: (event) => {
                event.accepted = !filterField.inputMethodComposing;
                if (event.accepted) root._openFirstHit();
            }
            Keys.onDownPressed: (event) => {
                event.accepted = !filterField.inputMethodComposing;
                if (event.accepted) root.enterResults(false);
            }
            Keys.onUpPressed: (event) => {
                event.accepted = !filterField.inputMethodComposing;
                if (event.accepted) root.enterResults(true);
            }
        }

        // "#личное  #hr  #работа": a click shows the notes with that label,
        // a second one shows all again (APP-320).
        Flow {
            objectName: "notes-tag-chips"
            visible: !root.taskScope && root.tagChips.length > 0
            Layout.fillWidth: true
            spacing: Theme.spXs
            Repeater {
                model: root.tagChips
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    readonly property bool active: root.filter.trim().toLowerCase() === "#" + chip.modelData.id
                    objectName: "notes-tag-" + chip.modelData.id
                    implicitWidth: Math.min(parent.width, chipText.implicitWidth + 2 * Theme.spSm)
                    implicitHeight: Theme.px(22)
                    radius: height / 2
                    color: chip.active ? Theme.accentSoft : chipCA.hovered ? Theme.panel3 : "transparent"
                    border.width: 1
                    border.color: chip.active ? Theme.accent : Theme.border
                    Text {
                        id: chipText
                        anchors.centerIn: parent
                        width: Math.max(0, chip.width - 2 * Theme.spSm)
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: "#" + chip.modelData.id
                        color: chip.active ? Theme.accentStrong : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    ClickArea {
                        id: chipCA
                        label: chipText.text
                        tip: (chipText.truncated ? chipText.text + " · " : "") + I18n.count(chip.modelData.count, "notes.tag.count")
                        checkable: true
                        checked: chip.active
                        onActivated: root.setFilter(chip.active ? "" : "#" + chip.modelData.id)
                    }
                }
            }
        }

        // A quick note closed with Escape is still the original, editable
        // draft. There is no second Note id, sync target or Delete action.
        Rectangle {
            objectName: "quick-note-draft-row"
            visible: root.draftMatches
            Layout.fillWidth: true
            implicitHeight: quickText.implicitHeight + 2 * Theme.spSm
            radius: Theme.radiusMd
            color: draftAction.hovered ? Theme.panel2 : "transparent"
            Column {
                id: quickText
                x: Theme.spMd
                width: Math.max(0, parent.width - 2 * x)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spXs
                Text {
                    width: parent.width
                    text: I18n.t("work.quickDraft")
                    color: Theme.accentStrong
                    font.pixelSize: Theme.fsSm
                    font.family: Theme.fontUi
                    elide: Text.ElideRight
                }
                Text {
                    id: draftTitle
                    width: parent.width
                    text: Plain.prefix(root.quickDraft, 100).text.replace(/\s+/g, " ").trim()
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
            }
            ClickArea {
                id: draftAction
                objectName: "quick-note-continue"
                label: I18n.t("work.quick") + " · " + draftTitle.text
                onActivated: root.openQuickDraft()
                Keys.onUpPressed: root.focusFilter()
                Keys.onDownPressed: root.enterResults(false, true)
            }
        }
        // A dedicated list on request. Search still reaches a task note
        // without having to know where the text was written.
        Rectangle {
            objectName: "task-notes-group"
            visible: !root.docs && !root.taskScope && root.taskNoteCount > 0
            Layout.fillWidth: true
            implicitHeight: Math.max(Theme.px(32), taskGroupTitle.implicitHeight + 2 * Theme.spSm)
            radius: Theme.radiusMd
            color: taskToggle.hovered ? Theme.panel2 : "transparent"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spMd
                anchors.rightMargin: Theme.spMd
                spacing: Theme.spSm
                Icon {
                    name: "list"
                    size: Theme.fsMd
                    color: Theme.textMuted
                }
                Text {
                    id: taskGroupTitle
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: I18n.t("notes.taskNotes")
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.weight: Theme.fwTitle
                    wrapMode: Text.Wrap
                    color: Theme.text
                }
                Text {
                    text: String(root.taskNoteCount)
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    color: Theme.textMuted
                }
                Icon { name: "chevron-right"; size: Theme.fsSm; color: Theme.textMuted }
            }
            ClickArea {
                id: taskToggle
                objectName: root.taskScope ? "" : "task-notes-toggle"
                label: taskGroupTitle.text + " · " + root.taskNoteCount
                showTip: false
                onActivated: root.toggleTaskNotes()
                Keys.onDownPressed: {
                    if (!root.tasksExpanded) root.toggleTaskNotes();
                    root.enterResults(false);
                }
            }
        }

        EmptyState {
            objectName: "notes-empty"
            // No notes, even with pinned links and snippets listed (R3-134).
            visible: !root.taskScope && !root.draftMatches && root.displayRows.length === 0 && !root.taskSearchBusy && !root.taskNoteCount
                && !root.firstLink && !(root.docs && root.docTab === "page" && !root.filter)
            Layout.fillWidth: true
            Layout.topMargin: root.fullList && !root.compact ? Theme.px(74) : Theme.sp2xl
            compact: root.compact
            glyph: root.links ? "link" : root.docs && root.docTab === "contact" ? "person" : ""
            title: root.docs ? I18n.t(root.filter.length ? "docs.noPageMatches" : root.links ? "docs.noLinks"
                                     : root.docTab === "contact" ? "docs.noContacts" : "docs.noSnippets")
                 : I18n.t(root.filter.length ? "notes.noMatches" : "notes.empty")
            line: root.filter.length ? I18n.t("notes.noMatches.hint")
                : !root.docs ? I18n.keyHint("notes.new", "notes.empty.line", "notes.newNote")
                : root.links ? I18n.t("docs.addLink")
                : root.docTab === "contact" ? I18n.t("knowledge.contact.new") : ""
            lineLink: line.length > 0
            onLineActivated: {
                if (root.filter.length > 0) root.setFilter("");
                else if (!root.docs) newMA.activated();
                else if (root.links) root.newLink();
                else if (root.docTab === "contact") root.editItem("contact", {idx:-1});
            }
            // An action, not words in a sentence (A4-25).
            Text {
                id: importLink
                objectName: "notes-empty-import"
                visible: !root.docs && root.filter.length === 0
                anchors.horizontalCenter: parent.horizontalCenter
                textFormat: Text.PlainText
                text: I18n.t("notes.empty.import")
                color: importCA.hovered ? Theme.text : Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.underline: true
                ClickArea {
                    id: importCA
                    label: importLink.text
                    role: Accessible.Link
                    showTip: false
                    onActivated: root.importRequested()
                }
            }
        }

        ListView {
            id: list
            objectName: "note-list"
            Accessible.name: I18n.t(root.docs ? "siderail.docs" : "siderail.notes")
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Theme.sp2xs
            model: root.displayRows
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            // Keyboard (design audit DES-3): Tab lands on the list, ↑/↓ open
            // the next note, the menu key (or Shift+F10) opens the open
            // note's menu — pin and delete had no keyboard path.
            activeFocusOnTab: true
            // The view's own keyboard surface, not a stray control (Main's
            // _focusOnControl): g t, ?, :, / and u work here as on any view
            // (A4-5) - u brings back a note just deleted from this list (A4-9).
            readonly property bool viewSurface: true
            Accessible.role: Accessible.List
            // Deleting from the keyboard (dogfood 2026-10-19): Del in the
            // Classic keymap, d d (and Del) in Vim — Main asks here first.
            // The note or page the list is on goes, with Undo in the toast.
            readonly property var claimedKeys: ["notes.delete"]
            function claimLive(id) { return id === "notes.delete" && root.deleteTargetKind().length > 0; }
            function runClaimed(id) {
                if (id !== "notes.delete") return false;
                root.deleteCurrent();
                return true;
            }
            Keys.onUpPressed: { root.step(-1); if (!root.docs) Qt.callLater(root._activeRowItem); }
            Keys.onDownPressed: { root.step(1); if (!root.docs) Qt.callLater(root._activeRowItem); }
            // Esc on the list is as far out as Esc goes in Knowledge: it
            // stays here. It went on into the note's text, so Esc, Esc, Esc
            // ended up typing again (A4-6).
            Keys.onShortcutOverride: (event) => {
                if (event.key === Qt.Key_Escape && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier) event.accepted = true;
            }
            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Escape && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier) {
                    if (root.taskScope || root.taskCursor) root.taskBack();
                    event.accepted = true;
                    return;
                }
                if (root.taskCursor && root.reader && event.matches(StandardKey.Copy)) {
                    event.accepted = true;
                    if (root.taskRowSelected() && root.reader.flush()) root.copyTaskNote(root.reader.hit);
                    return;
                }
                if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                    root.openCursorMenu();
                    event.accepted = true;
                    return;
                }
                // The row menu says "Open ↵"; j / k are ↓ / ↑ as in every
                // list with a cursor (IDIOT-KNOW-8).
                const mods = event.modifiers & ~Qt.KeypadModifier;
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && mods === Qt.NoModifier) {
                    root.openSelected();
                    event.accepted = true;
                } else if (AppController.keyMatches("board.cursorDown", event.key, event.modifiers, event.text, event.nativeScanCode)
                           || AppController.keyMatches("board.cursorUp", event.key, event.modifiers, event.text, event.nativeScanCode)) {
                    // The keymap's own down / up (j / k in Vim), as a cursor
                    // does in every list; arrows always (above).
                    root.step(AppController.keyMatches("board.cursorDown", event.key, event.modifiers, event.text,
                                                       event.nativeScanCode) ? 1 : -1);
                    if (!root.docs) Qt.callLater(root._activeRowItem);
                    event.accepted = true;
                }
            }

            delegate: Loader {
                required property var modelData
                width: list.width
                sourceComponent: modelData.kind === "header" ? headerRow
                               : modelData.kind === "taskNote" ? taskNoteRow
                               : modelData.kind === "note" ? noteRow : docRow
                onLoaded: item.rowData = modelData
            }

            Component {
                id: headerRow
                Item {
                    id: headerItem
                    property var rowData: ({})
                    // When only loose notes exist, the pane title already
                    // labels this group. Keep the header in the stable model.
                    readonly property bool redundant: !!rowData.loose && !!rowData.first && !root.tasksExpanded
                    height: redundant ? 0 : Theme.px(headerItem.rowData.first ? 32 : 41)
                    visible: !redundant
                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: Theme.spMd
                        anchors.rightMargin: Theme.spMd
                        anchors.bottomMargin: Theme.spSm
                        spacing: Theme.spSm
                        Icon {
                            visible: !!headerItem.rowData.icon
                            name: headerItem.rowData.icon || "folder"
                            size: Theme.fsSm
                            color: Theme.textMuted
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: headerItem.rowData.label || ""
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwTitle
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: !!headerItem.rowData.count && !root.fullList && !root.compact
                            text: headerItem.rowData.count || ""
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            font.features: Theme.tabularNums
                        }
                    }
                    // A folder header is the folder: right-click renames it or
                    // removes it (its notes move up a level, none are lost).
                    property AppMenu menu: null
                    MouseArea {
                        anchors.fill: parent
                        enabled: (headerItem.rowData.folder || "").length > 0
                        acceptedButtons: Qt.RightButton
                        onClicked: root.menuFor(headerItem).popup()
                    }
                    readonly property Component menuComponent: AppMenu {
                        AppMenuItem {
                            text: I18n.t("notes.folder.rename")
                            onTriggered: root.renameFolder(headerItem.rowData.folder)
                        }
                        AppMenuSeparator {}
                        AppMenuItem {
                            text: I18n.t("notes.folder.remove")
                            danger: true
                            onTriggered: AppController.removeNoteFolder(headerItem.rowData.folder)
                        }
                    }
                }
            }

            Component {
                id: docRow
                Rectangle {
                    id: drow
                    property var rowData: ({})
                    readonly property bool page: rowData.kind === "page"
                    readonly property bool link: rowData.kind === "ref"
                    readonly property bool narrow: width < Theme.px(620)
                    readonly property bool current: page ? rowData.id === root.openPageId
                        : rowData.kind === "snippet" && root.shownKey === "snippet:" + rowData.idx
                    readonly property bool hasChildren: page && rowData.hasChildren && root.filter.trim().length === 0
                    readonly property bool folded: hasChildren && root.collapsedPages.includes(rowData.id)
                    objectName: "knowledge-" + (rowData.kind || "") + "-row"
                    readonly property string detail: link ? root.linkDetail(rowData.url, rowData.name)
                        : rowData.kind === "contact" ? rowData.handle || ""
                        : page && root.filter.trim().length && rowData.depth ? rowData.path || "" : rowData.snippetLine || ""
                    height: Theme.px(link || detail ? (root.compact ? 53 : 62) : (root.compact ? 36 : 41))
                    radius: Theme.radiusMd
                    color: current ? Theme.workFill : drowCA.hovered ? Theme.surfaceCardHover : "transparent"
                    border.color: current ? Theme.workEdge : "transparent"
                    property AppMenu menu: null
                    function openMenu() { root.menuFor(drow).popup(drow, Theme.spXl, drow.height / 2); }
                    FocusRing {
                        visible: list.activeFocus && list.currentItem === drow.parent
                        anchors.margins: Theme.spXs
                    }
                    Rectangle {
                        visible: drow.link && !drowCA.hovered
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.leftMargin: drow.narrow ? 0 : Theme.px(54)
                        anchors.right: parent.right
                        height: 1
                        color: Theme.border
                    }
                    RowLayout {
                        z: 1
                        anchors.fill: parent
                        anchors.leftMargin: drow.page && !root.filter.trim().length
                            ? Math.min(drow.width / 3, (drow.rowData.depth || 0) * Theme.px(17)) : Theme.spXs
                        anchors.rightMargin: Theme.spMd
                        spacing: Theme.spSm
                        // Only the chevron folds the subtree. Clicking the title opens the page.
                        Item {
                            visible: drow.page
                            Layout.preferredWidth: Theme.px(24)
                            Layout.fillHeight: true
                            Icon {
                                visible: drow.hasChildren
                                anchors.centerIn: parent
                                name: drow.folded ? "chevron-right" : "chevron-down"
                                color: drow.current ? Theme.accentStrong : Theme.textDim
                                size: Theme.px(15)
                            }
                            ClickArea {
                                objectName: "docs-page-toggle"
                                visible: drow.hasChildren
                                label: I18n.t("docs.toggleChildren").arg(drow.rowData.name || "")
                                onActivated: root.togglePage(drow.rowData.id)
                            }
                        }
                        Rectangle {
                            visible: !(drow.link && drow.width < Theme.px(410))
                            Layout.preferredWidth: drow.link && !drow.narrow ? Theme.px(36) : Theme.px(18)
                            Layout.preferredHeight: Layout.preferredWidth
                            Layout.rightMargin: drow.link ? Theme.spSm : 0
                            color: drow.link && !drow.narrow ? Theme.panel2 : "transparent"
                            radius: Theme.radiusMd
                            Icon {
                                anchors.centerIn: parent
                                name: drow.link ? "link" : drow.rowData.kind === "contact" ? "person" : "doc"
                                size: Theme.px(16)
                                color: drow.current || drow.link ? Theme.accentStrong : Theme.textMuted
                            }
                        }
                        Text {
                            visible: drow.rowData.kind === "snippet" && !!drow.rowData.tag
                            text: drow.rowData.tag || ""
                            textFormat: Text.PlainText
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            color: Theme.textDim
                        }
                        GridLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            columns: 1
                            columnSpacing: Theme.spLg
                            rowSpacing: Theme.sp2xs
                            Text {
                                id: drowTitle
                                objectName: "docs-row-title"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 3
                                text: drow.link ? drow.rowData.name || "" : drow.rowData.title || ""
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: drow.current ? Theme.textStrong : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: root.compact ? Theme.fsSm : Theme.fsMd
                                font.weight: drow.current ? Theme.fwTaskTitle : Theme.fwTitle
                            }
                            Text {
                                objectName: "docs-link-host"
                                visible: drow.detail.length > 0
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 2
                                text: drow.detail
                                textFormat: Text.PlainText
                                elide: drow.link ? Text.ElideMiddle : Text.ElideRight
                                font.family: Theme.fontUi
                                font.pixelSize: root.compact ? Theme.fsXs : Theme.fsSm
                                color: Theme.textMuted
                            }
                        }
                        LinkAction {
                            objectName: "docs-contact-copy"
                            visible: drow.rowData.kind === "contact" && !!drow.rowData.handle
                            label: I18n.t("docs.copyContact")
                            glyph: "copy"
                            onActivated: root.copyItem(drow.rowData)
                        }
                        Row {
                            visible: drow.link
                            spacing: Theme.spXs
                            LinkAction {
                                objectName: "docs-link-pin"
                                glyph: "star"
                                label: I18n.t(drow.rowData.pinned ? "notes.unpin" : "notes.pin")
                                highlighted: !!drow.rowData.pinned
                                onActivated: root.pinItem(drow.rowData)
                            }
                            LinkAction {
                                objectName: "docs-link-copy"
                                glyph: "copy"
                                label: I18n.t("docs.copyAddress")
                                onActivated: root.copyItem(drow.rowData)
                            }
                            LinkAction {
                                objectName: "docs-link-open"
                                glyph: "arrow-out"
                                label: I18n.t(/^https?:\/\//i.test(drow.rowData.url || "") ? "docs.openBrowser" : "md.link.web.open")
                                withLabel: drow.width >= Theme.px(480)
                                highlighted: true
                                onActivated: root.refActivated(drow.rowData.url)
                            }
                        }
                    }
                    // A click opens what has an inside (a page, a snippet) in
                    // the document, opens a link, copies a contact's handle; a
                    // double click copies what the row holds. A link waits out
                    // the double-click time, so copying it does not open it.
                    ClickArea {
                        id: drowCA
                        label: [drow.rowData.title, drow.detail].filter(Boolean).join(" · ")
                        // The name is written on the row: a tip only when it is
                        // cut. It hung over "Pinned" on arrival (EYE-19).
                        showTip: drowTitle.truncated || drow.link || drow.detail.length > 0
                        tip: drow.link ? drow.rowData.url : drow.rowData.path || drow.detail
                        role: drow.link ? Accessible.Link : Accessible.ListItem
                        onActivated: {
                            const r = drow.rowData;
                            if (r.kind === "ref") {
                                refOpen.owner = AppController.activeProfileId;
                                refOpen.url = r.url;
                                refOpen.restart();
                            } else root.openDocRow(r);
                        }
                        onDoubleActivated: {
                            refOpen.stop();
                            // The contact's first click copied it already.
                            if (drow.rowData.kind !== "contact") root.copyItem(drow.rowData);
                        }
                    }
                    Timer {
                        id: refOpen
                        readonly property var hints: Qt.styleHints
                        property string owner: ""
                        property string url: ""
                        interval: hints.mouseDoubleClickInterval
                        onTriggered: {
                            if (root.visible && root.links && owner === AppController.activeProfileId
                                    && url && url === drow.rowData.url) root.refActivated(url);
                        }
                    }
                    // Right-click: pin a reference, rename or delete a page,
                    // edit or delete a snippet, a link or a contact.
                    MouseArea {
                        anchors.fill: parent
                        enabled: drow.rowData.kind !== undefined
                        acceptedButtons: Qt.RightButton
                        onClicked: root.menuFor(drow).popup()
                    }
                    readonly property Component menuComponent: AppMenu {
                        AppMenuItem {
                            objectName: "knowledge-item-open"
                            visible: drow.rowData.kind === "ref"
                            height: visible ? implicitHeight : 0
                            text: I18n.t("md.link.web.open")
                            onTriggered: root.refActivated(drow.rowData.url)
                        }
                        AppMenuItem {
                            objectName: "knowledge-item-copy"
                            visible: drow.rowData.kind !== undefined
                            height: visible ? implicitHeight : 0
                            text: I18n.t("docs.copy")
                            onTriggered: root.copyItem(drow.rowData)
                        }
                        AppMenuItem {
                            objectName: "knowledge-ref-pin"
                            visible: drow.rowData.kind === "ref"
                            height: visible ? implicitHeight : 0
                            text: drow.rowData.pinned ? I18n.t("notes.unpin") : I18n.t("notes.pin")
                            onTriggered: root.pinItem(drow.rowData)
                        }
                        AppMenuItem {
                            objectName: "docs-new-child"
                            visible: drow.page
                            height: visible ? implicitHeight : 0
                            text: I18n.t("docs.newSubpage")
                            onTriggered: root.createPageRequested(drow.rowData.id)
                        }
                        AppMenuItem {
                            objectName: "docs-edit-location"
                            visible: drow.page
                            height: visible ? implicitHeight : 0
                            text: I18n.t("docs.editPage")
                            onTriggered: root.editPageRequested(drow.rowData.id)
                        }
                        AppMenuItem {
                            visible: drow.rowData.kind === "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t("notes.rename")
                            onTriggered: root.renamePage(drow.rowData.id)
                        }
                        AppMenuItem {
                            visible: drow.rowData.kind === "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t(drow.rowData.hasChildren ? "docs.deletePageTree" : "common.delete")
                            danger: true
                            onTriggered: root.askRemovePage(drow.rowData.id)
                        }
                        AppMenuItem {
                            objectName: "knowledge-item-edit"
                            visible: drow.rowData.kind !== "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t("knowledge.edit")
                            onTriggered: root.editItem(drow.rowData.kind, drow.rowData)
                        }
                        AppMenuItem {
                            objectName: "knowledge-item-delete"
                            visible: drow.rowData.kind !== "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t("common.delete")
                            danger: true
                            onTriggered: root.deleteItem(drow.rowData)
                        }
                    }
                }
            }

            Component {
                id: taskNoteRow
                Rectangle {
                    id: entry
                    property var rowData: ({})
                    objectName: "task-note-row-" + (rowData.id || "")
                    readonly property bool selected: !!rowData.id && rowData.id === root.taskCursor
                    readonly property string sourceLabel: [rowData.instance,
                        rowData.archived ? I18n.t("filter.archived") : ""].filter(Boolean).join(" · ")
                    readonly property string caption: [rowData.key, rowData.title, sourceLabel].filter(Boolean).join(" · ")
                    readonly property string summary: rowData.excerpt || ""
                    height: taskContent.implicitHeight + 2 * Theme.spMd
                    radius: Theme.radiusMd
                    property AppMenu menu: null
                    color: selected ? Theme.workFill : over.hovered || entry.menu?.opened ? Theme.panel2 : "transparent"
                    Accessible.role: Accessible.ListItem
                    Accessible.name: summary
                    Accessible.description: caption
                    Accessible.selected: selected
                    Accessible.onPressAction: root.showTaskNote(rowData, true)
                    function openMenu(x = rowTrash.x, y = rowTrash.y + rowTrash.height) {
                        taskPeek.origin = null;
                        if (!root.currentTaskNote(rowData)) return;
                        list.forceActiveFocus(Qt.OtherFocusReason);
                        root.showTaskNote(rowData, false);
                        if (!root.reader || !root.reader.flush()) return;
                        const actions = root.menuFor(entry);
                        actions.expected = root.reader.buffer.savedText;
                        actions.popup(entry, x, y);
                    }
                    HoverHandler { id: over }
                    FocusRing {
                        anchors.margins: 0
                        radius: entry.radius
                        visible: entry.selected && list.activeFocus && AppController.keyboardNavigation
                    }
                    Rectangle {
                        visible: entry.selected && !(list.activeFocus && AppController.keyboardNavigation)
                        width: Theme.px(3)
                        height: taskContent.implicitHeight
                        radius: width / 2
                        color: Theme.accentStrong
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spXs
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    ColumnLayout {
                        id: taskContent
                        anchors.left: parent.left
                        anchors.right: rowTrash.left
                        anchors.leftMargin: Theme.spLg
                        anchors.rightMargin: Theme.spXs
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spXs
                        Text {
                            id: summaryLine
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.StyledText
                            text: Plain.highlightHit(entry.summary, entry.rowData.anchor || "", Theme.accentStrong)
                            font.family: Theme.fontUi
                            font.pixelSize: root.compact ? Theme.fsSm : Theme.fsMd
                            color: Theme.text
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            TicketSource {
                                visible: !!provider
                                provider: entry.rowData.provider || ""
                                size: Theme.fsSm
                            }
                            Text {
                                id: taskKeyLabel
                                Layout.maximumWidth: taskContent.width * (entry.sourceLabel ? 0.4 : 0.48)
                                textFormat: Text.PlainText
                                text: entry.rowData.shortKey || entry.rowData.key || ""
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                                color: entry.selected ? Theme.accentStrong : Theme.textMuted
                                elide: Text.ElideMiddle
                            }
                            Text {
                                id: taskTitleLabel
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                textFormat: Text.StyledText
                                text: Plain.highlightHit(entry.sourceLabel || entry.rowData.title || "",
                                    entry.sourceLabel ? "" : entry.rowData.titleHit || "", Theme.accentStrong)
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                color: Theme.textMuted
                                elide: entry.sourceLabel ? Text.ElideMiddle : Text.ElideRight
                            }
                        }
                    }
                    MouseArea {
                        id: taskClick
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        readonly property bool peek: containsMouse && !pressed && !entry.selected && !entry.menu?.opened
                            && !list.moving && !trashRepeat.running && !!entry.rowData.id
                            && entry.rowData.profile === AppController.activeProfileId
                        onPeekChanged: {
                            if (!peek && taskPeek.origin === entry) taskPeek.origin = null;
                        }
                        // Passing over rows on the way to a different button
                        // must not read the text of every note under the mouse.
                        Timer {
                            interval: 340
                            running: taskClick.peek
                            onTriggered: taskClick.showPeek()
                        }
                        function showPeek() {
                            if (!peek) return;
                            const row = entry.rowData;
                            const body = AppController.taskLocalNotes(row.id);
                            let text = body.slice(0, 360).trim();
                            if (row.anchor && !text.includes(row.anchor)) text = entry.summary;
                            else if (body.length > 360) text = text.replace(/[\uD800-\uDBFF]$/, "") + "…";
                            if (!text || (text === entry.summary && !summaryLine.truncated && !taskKeyLabel.truncated
                                    && !taskTitleLabel.truncated && !entry.sourceLabel && !row.shortKey)) return;
                            taskPeek.text = text;
                            taskPeek.task = entry.caption;
                            taskPeek.origin = entry;
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) entry.openMenu(mouse.x, mouse.y);
                            else if (mouse.x >= rowTrash.x && !rowTrash.enabled) return;
                            else {
                                list.forceActiveFocus(Qt.MouseFocusReason);
                                root.showTaskNote(entry.rowData, !!entry.rowData.anchor);
                            }
                        }
                    }
                    NoteToolButton {
                        id: rowTrash
                        objectName: "task-note-trash-" + (entry.rowData.id || "")
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spMd
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(26)
                        height: width
                        label: I18n.t("notes.deleteTaskNoteTip").arg(entry.rowData.key || entry.rowData.id || "")
                        shortcutId: entry.selected && list.activeFocus ? "notes.delete" : ""
                        glyph: "trash"
                        danger: true
                        visible: over.hovered || entry.menu?.opened || focused
                            || (entry.selected && list.activeFocus && AppController.keyboardNavigation)
                        enabled: root.canClickTrash && (entry.selected || !root.taskSearchBusy)
                        onActivated: root.removeTaskNote(entry.rowData, "", true)
                    }
                    readonly property Component menuComponent: AppMenu {
                        id: taskMenu
                        property string expected: ""
                        onClosed: expected = ""
                        AppMenuItem {
                            text: I18n.t("notes.editTaskNote")
                            keyText: "↵"
                            onTriggered: root.showTaskNote(entry.rowData, true)
                        }
                        AppMenuItem {
                            text: I18n.t("notes.openTaskNote")
                            onTriggered: root.openTaskNote(entry.rowData)
                        }
                        AppMenuItem {
                            text: I18n.t("notes.copyTaskNote")
                            onTriggered: root.copyTaskNote(entry.rowData)
                        }
                        AppMenuSeparator {}
                        AppMenuItem {
                            objectName: "task-note-menu-delete"
                            text: I18n.t("notes.deleteTaskNote")
                            keyText: I18n.shortcut("notes.delete")
                            danger: true
                            onTriggered: root.removeTaskNote(entry.rowData, taskMenu.expected)
                        }
                    }
                }
            }

            Component {
                id: noteRow
                Rectangle {
                    id: row
                    property var rowData: ({})
                    readonly property var note: rowData.note || ({})
                    objectName: "note-row-" + (row.note.id || "")
                    // Ask the lightweight model for an excerpt only for live
                    // delegates. Never materialize the full body in this list.
                    // Saves update a single preview without replacing the rows
                    // model, changing the order or losing the scroll position.
                    readonly property string matched: row.note.hint || row.note.excerpt || row.note.path
                        || (row.note.pinned ? row.note.folder : "") || ""
                    readonly property bool usePreview: root.previews && !row.matched && !!row.note.id
                    property int previewRevision: 0
                    readonly property string detail: {
                        if (!row.usePreview) return row.matched;
                        if (row.previewRevision < 0) return "";
                        const notes = AppController.notes;
                        const at = notes.indexOfId(row.note.id);
                        return at < 0 ? "" : notes.data(notes.index(at, 0), root.excerptRole) || "";
                    }
                    Connections {
                        target: AppController.notes
                        enabled: row.usePreview
                        function onDataChanged(top: var, bottom: var, roles: var) {
                            if (top.row !== bottom.row || AppController.notes.data(top, root.idRole) === row.note.id)
                                row.previewRevision++;
                        }
                        function onModelReset() { row.previewRevision++; }
                    }
                    height: Theme.px(detail.length ? (root.compact ? 46 : 54) : (root.compact ? 32 : 38))
                    radius: Theme.radiusMd
                    readonly property bool current: !root.taskCursor && row.note.id === AppController.activeNoteId && root.openPageId.length === 0
                    color: current ? Theme.workFill : rowMA.containsMouse ? Theme.panel2 : "transparent"
                    border.color: current ? Theme.workEdge : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Accessible.role: Accessible.ListItem
                    Accessible.name: row.note.title || ""
                    Accessible.selected: row.current
                    Accessible.description: row.detail
                    property AppMenu menu: null
                    // The row sits in a Loader, the ListView's delegate.
                    readonly property bool listFocused: !!row.parent && !!row.parent.ListView.view
                                                        && row.parent.ListView.view.activeFocus
                    function openMenu() { root.menuFor(row).popup(row, Theme.spXl, row.height / 2); }
                    FocusRing {
                        anchors.margins: 0
                        radius: row.radius
                        visible: row.current && row.listFocused
                        z: 10
                    }


                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spMd
                        anchors.topMargin: Theme.spXs; anchors.bottomMargin: Theme.spXs
                        spacing: 0
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Icon {
                                visible: !!row.note.path
                                name: "doc"
                                size: Theme.fsSm
                                color: row.current ? Theme.accentStrong : Theme.textMuted
                            }
                            Text {
                                id: noteTitleTxt
                                textFormat: Text.PlainText
                                text: row.note.title || ""
                                color: row.current ? Theme.textStrong : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: root.compact ? Theme.fsSm : Theme.fsMd
                                font.weight: row.current ? Theme.fwTaskTitle : Theme.fwTitle
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                            }
                            KeyHint {
                                objectName: "note-step-hint"
                                always: true
                                keys: !root.stepHints || !row.note.id ? ""
                                      : row.note.id === root._stepNeighbours.prev ? I18n.shortcut("notes.prev.alt")
                                      : row.note.id === root._stepNeighbours.next ? I18n.shortcut("notes.next.alt") : ""
                            }
                            // A pin is only worth drawing where it is not
                            // already implied by the section it is under.
                            Text {
                                visible: row.note.pinned && row.rowData.inPinnedSection !== true
                                textFormat: Text.PlainText
                                text: "•"
                                color: Theme.accent
                                font.pixelSize: Theme.fsMd
                            }
                        }
                        Text {
                            id: noteDetail
                            objectName: "note-preview-" + (row.note.id || "")
                            textFormat: Text.PlainText
                            text: row.detail
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: root.compact ? Theme.fsXs : Theme.fsSm
                            Layout.minimumWidth: 0
                            elide: row.note.path || row.note.hint ? Text.ElideMiddle : Text.ElideRight
                            Layout.fillWidth: true
                            visible: row.detail.length > 0
                        }
                    }

                    MouseArea {
                        id: rowMA
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        QQC.ToolTip.visible: containsMouse && !drag.active
                                             && (!!row.note.path || noteTitleTxt.truncated || noteDetail.truncated)
                        QQC.ToolTip.delay: 550
                        QQC.ToolTip.text: [noteTitleTxt.truncated ? row.note.title : "", row.note.path || row.detail].filter(Boolean).join("\n")
                        // APP-116: drag a note onto another to merge it in.
                        // The ghost moves, not the row, so the list stays put.
                        drag.target: dragGhost
                        drag.threshold: Theme.spMd
                        onPressed: (mouse) => {
                            if (mouse.button !== Qt.LeftButton) return;
                            const p = row.mapToItem(root, 0, 0);
                            dragGhost.x = p.x; dragGhost.y = p.y;
                            dragGhost.width = row.width;
                            dragGhost.noteId = row.note.id;
                            dragGhost.title = row.note.title || "";
                        }
                        onReleased: {
                            if (dragGhost.dragging) dragGhost.Drag.drop();
                            dragGhost.dragging = false;
                            dragGhost.noteId = "";
                            dragGhost.overTitle = "";
                        }
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) root.menuFor(row).popup();
                            else if (root.filter.trim().length) root.openNoteHit(row.note);
                            else root.noteActivated(row.note.id);
                        }
                    }
                    Connections {
                        target: rowMA.drag
                        function onActiveChanged() {
                            if (rowMA.drag.active) dragGhost.dragging = true;
                        }
                    }
                    DropArea {
                        id: rowDrop
                        objectName: "note-drop-" + (row.note.id || "")
                        anchors.fill: parent
                        keys: ["heap-note"]
                        onEntered: (drag) => {
                            drag.accepted = drag.source === dragGhost && dragGhost.noteId !== row.note.id;
                            if (drag.accepted) dragGhost.overTitle = row.note.title || "";
                        }
                        onExited: if (dragGhost.overTitle === (row.note.title || "")) dragGhost.overTitle = ""
                        onDropped: (drop) => {
                            if (drop.source !== dragGhost || dragGhost.noteId === row.note.id) return;
                            drop.accept();
                            AppController.mergeNotes(dragGhost.noteId, row.note.id);
                        }
                    }
                    // Where a drop would land: outlined, and the ghost says so.
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: Theme.accentSoft
                        border.color: Theme.accent
                        border.width: 1
                        visible: rowDrop.containsDrag && dragGhost.noteId !== row.note.id
                        z: 9
                    }

                    // The note's menu (R2-062, sheet X/N-Menus-Other). Merging
                    // stays on drag and drop: a row dropped on another.
                    readonly property Component menuComponent: AppMenu {
                        objectName: "note-row-menu"
                        AppMenuHeader {
                            text: I18n.t("notes.menu.header").arg(row.note.title || "")
                        }
                        AppMenuItem {
                            objectName: "note-menu-open"
                            text: I18n.t("notes.menu.open")
                            keyText: "↵"
                            onTriggered: root.openNoteHit(row.note)
                        }
                        AppMenuItem {
                            objectName: "note-menu-pin"
                            text: row.note.pinned ? I18n.t("notes.unpin") : I18n.t("notes.pin")
                            onTriggered: AppController.setNotePinned(row.note.id, !row.note.pinned)
                        }
                        AppMenuItem {
                            objectName: "note-menu-rename"
                            text: I18n.t("notes.menu.rename")
                            shortcutId: "notes.rename"
                            onTriggered: root.renameNote(row.note.id, row.note.title, row.note.folder)
                        }
                        AppMenuItem {
                            objectName: "note-menu-copy-link"
                            text: I18n.t("notes.menu.copyLink")
                            onTriggered: root.copyNoteLinkRequested(row.note.id, row.note.title || "", row.note.folder || "")
                        }
                        AppMenuItem {
                            objectName: "note-menu-export"
                            text: I18n.t("notes.menu.export")
                            onTriggered: root.exportNote(row.note.id, row.note.title || "")
                        }
                        AppMenuSeparator {}
                        AppMenuItem {
                            objectName: "note-menu-delete"
                            text: I18n.t("common.delete")
                            danger: true
                            // The keyboard stays on the list: it fell into the
                            // next note's text, where u was typed instead of
                            // bringing the note back (A4-9).
                            onTriggered: {
                                root._reclaim = true;
                                AppController.deleteNote(row.note.id);
                                Qt.callLater(root.reclaimFocus);
                            }
                        }
                    }
                }
            }
        }
    }

    // What a note drag carries: the note's id, drawn as a chip under the
    // pointer. Dropped on another row, that row merges it in (APP-116).
    Rectangle {
        id: dragGhost
        objectName: "note-drag-ghost"
        property string noteId: ""
        property string title: ""
        // Set by the row being dragged while its drag is live.
        property bool dragging: false
        // The note under the pointer that would take this one in.
        property string overTitle: ""
        visible: dragging
        height: 32
        z: 100
        radius: Theme.radiusMd
        color: Theme.panel3
        border.color: Theme.borderStrong
        opacity: 0.95
        Drag.active: dragging
        Drag.keys: ["heap-note"]
        Drag.source: dragGhost
        Drag.hotSpot.x: Theme.spXl
        Drag.hotSpot.y: height / 2
        Text {
            anchors.fill: parent
            anchors.leftMargin: Theme.spXl; anchors.rightMargin: Theme.spMd
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: dragGhost.overTitle.length > 0 ? I18n.t("notes.dropToMerge").arg(dragGhost.overTitle) : dragGhost.title
            color: Theme.text
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
    }

    property var _folderPopup: null
    readonly property Component _folderPopupFactory: QQC.Dialog {
        PopupArrival { popup: folderPopup }
        id: folderPopup
        objectName: "note-folder-rename"
        property string folder: ""
        readonly property bool canRename: /[^\s/]/.test(folderName.text)
        focus: true
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(Theme.px(380), QQC.Overlay.overlay)
        title: I18n.t("notes.folder.rename").replace(/…$/, "")
        header: DialogHeader { text: folderPopup.title }

        function openFor(folder) {
            folderPopup.folder = folder;
            folderName.text = folder;
            folderPopup.open();
            folderName.forceActiveFocus();
            folderName.selectAll();
        }
        function commit() {
            // Removing the folder has its own action. Clearing the name
            // during a rename must not move all descendants to the root.
            if (!folderPopup.opened || !folderPopup.canRename) return;
            AppController.renameNoteFolder(folderPopup.folder, folderName.text);
            folderPopup.close();
        }

        background: ModalSurface {}
        contentItem: QQC.TextField {
            id: folderName
            objectName: "note-folder-name"
            QQC.ContextMenu.menu: TextEditMenu { editor: folderName }
            Accessible.name: folderPopup.title
            placeholderText: I18n.t("notes.rename.folder")
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            background: FieldFrame {}
            onAccepted: folderPopup.commit()
        }
        footer: DialogFooter {
            topGap: Theme.spMd
            PillButton { text: I18n.t("common.cancel"); onClicked: folderPopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); enabled: folderPopup.canRename; primary: true; onClicked: folderPopup.commit() }
        }
    }

    component LinkAction: Rectangle {
        id: action
        required property string glyph
        required property string label
        property bool highlighted: false
        property bool withLabel: false
        signal activated()
        implicitHeight: Theme.px(32)
        implicitWidth: action.withLabel ? actionRow.implicitWidth + 2 * Theme.spMd : Theme.px(32)
        radius: Theme.radiusSm
        color: linkCA.hovered ? Theme.panel2 : "transparent"
        Row {
            id: actionRow
            anchors.centerIn: parent
            spacing: Theme.spXs
            Text {
                visible: action.withLabel
                text: action.label
                textFormat: Text.PlainText
                color: Theme.accentStrong
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: action.glyph
                size: Theme.px(17)
                color: action.highlighted ? Theme.accentStrong : Theme.textDim
            }
        }
        ClickArea {
            id: linkCA
            label: action.label
            showTip: !action.withLabel
            onActivated: action.activated()
        }
    }

    // A folder-like page can hide many pages behind a single row.
    SmallDialog {
        id: removeBranch
        objectName: "docs-delete-tree"
        property string pageId: ""
        property string profile: ""
        property string name: ""
        property var affected: []
        title: I18n.t("docs.deleteTreeQuestion").arg(removeBranch.name)
        fact: I18n.count(removeBranch.affected.length - 1, "docs.deleteTreeFact")
        onOpened: keepPages.forceActiveFocus(Qt.TabFocusReason)
        function confirm() {
            if (!removeBranch.opened) return;
            const id = removeBranch.pageId;
            const model = AppController.docPages;
            const row = model.indexOfId(id);
            const valid = removeBranch.profile === AppController.activeProfileId && row >= 0
                && String(model.data(model.index(row, 0), model.roleOf("title")) || "") === removeBranch.name
                && JSON.stringify(model.subtreeIds(id)) === JSON.stringify(removeBranch.affected);
            removeBranch.close();
            if (valid) root.removePage(id);
            else AppController.showToast(I18n.t("docs.treeChanged"));
        }
        buttons: [
            PillButton {
                id: keepPages
                objectName: "docs-delete-cancel"
                text: I18n.t("common.cancel")
                onClicked: removeBranch.close()
            },
            PillButton {
                objectName: "docs-delete-accept"
                text: I18n.t("common.delete")
                danger: true
                onClicked: removeBranch.confirm()
            }
        ]
    }

    // F2 and the page menu rename the selected page.
    property var _pageRenamePopup: null
    readonly property Component _pageRenamePopupFactory: QQC.Dialog {
        PopupArrival { popup: pageRenamePopup }
        id: pageRenamePopup
        objectName: "knowledge-page-rename"
        property string pageId: ""
        focus: true
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(Theme.px(380), QQC.Overlay.overlay)
        title: I18n.t("docs.renamePage").replace(/…$/, "")
        header: DialogHeader { text: pageRenamePopup.title }
        function openFor(id, title) {
            pageRenamePopup.pageId = id;
            pageName.text = title;
            pageRenamePopup.open();
            pageName.forceActiveFocus();
            pageName.selectAll();
        }
        function commit() {
            if (!pageRenamePopup.opened || !pageName.text.trim()) return;
            AppController.renameDocPage(pageRenamePopup.pageId, pageName.text.trim());
            pageRenamePopup.close();
        }
        background: ModalSurface {}
        contentItem: QQC.TextField {
            id: pageName
            QQC.ContextMenu.menu: TextEditMenu { editor: pageName }
            Accessible.name: I18n.t("notes.rename.name")
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            color: Theme.text
            background: FieldFrame {}
            onAccepted: pageRenamePopup.commit()
        }
        footer: DialogFooter {
            topGap: Theme.spMd
            PillButton { text: I18n.t("common.cancel"); onClicked: pageRenamePopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); enabled: !!pageName.text.trim(); primary: true; onClicked: pageRenamePopup.commit() }
        }
    }

    // A snippet (title, language, code), a link (title, ref, URL) or a
    // contact (name, role, Mattermost handle): new or edited, one dialog.
    property var _docDialog: null
    readonly property Component _docDialogFactory: QQC.Dialog {
        PopupArrival { popup: docDialog }
        id: docDialog
        objectName: "knowledge-doc-dialog"
        property string initialFields: ""
        property string owner: ""
        readonly property bool compact: !!parent && parent.height < Theme.px(580)
        function fields() { return JSON.stringify([f1.text, f2.text, f3.text, codeArea.text]); }
        function restoreFields(values) {
            f1.text = values[0];
            f2.text = values[1];
            f3.text = values[2];
            codeArea.text = values[3];
        }
        readonly property bool dirty: docDialog.visible && docDialog.fields() !== docDialog.initialFields
        function cancelDraft() {
            if (docDialog.dirty) discard.ask(() => docDialog.close());
            else docDialog.close();
        }
        function dismissTop() { docDialog.cancelDraft(); }
        function submitFromField(field, event) {
            if (field.inputMethodComposing || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)
                    || !(event.modifiers & Qt.ControlModifier)) return;
            event.accepted = true;
            if (!event.isAutoRepeat) docDialog.commit();
        }
        focus: true
        closePolicy: QQC.Popup.NoAutoClose
        QQC.Overlay.onPressed: {
            if (PopupStack.isTopmost(docDialog, QQC.Overlay.overlay)
                    && PopupStack.pressedOutside(docDialog, AppController.lastPressGlobalPos()))
                docDialog.cancelDraft();
        }
        property string kind: "snippet"
        property var at: ({})
        readonly property bool isNew: docDialog.kind === "ref" ? !(docDialog.at.sec >= 0) : !(docDialog.at.idx >= 0)
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: docDialog.compact ? Theme.spMd : Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(Theme.px(docDialog.kind === "snippet" ? 640 : 520), QQC.Overlay.overlay)
        height: Theme.popupHeight(implicitHeight, QQC.Overlay.overlay)
        header: DialogHeader { text: docDialog.title }
        title: I18n.t("knowledge." + docDialog.kind + (docDialog.isNew ? ".new" : ".edit"))
        function openFor(kind, data) {
            docDialog.owner = AppController.activeProfileId;
            docDialog.invalidAddress = false;
            docDialog.saveCopy = false;
            docDialog.kind = kind;
            docDialog.at = data;
            const v = (k) => String(data[k] || "");
            if (kind === "snippet") {
                f1.text = v("title"); f2.text = v("lang"); f3.text = ""; codeArea.text = v("code");
            } else if (kind === "ref") {
                f1.text = v("refTitle"); f2.text = v("ref"); f3.text = v("url"); codeArea.text = "";
            } else {
                f1.text = v("name"); f2.text = v("role"); f3.text = v("mm"); codeArea.text = "";
            }
            docDialog.initialFields = docDialog.fields();
            docDialog.open();
            f1.forceActiveFocus();
            f1.selectAll();
        }
        property bool invalidAddress: false
        property bool saveCopy: false
        // Old catalogues use array positions. A sync may change the item at
        // that position while this draft is parked in another profile.
        function sameEntry(d: var, current: var): bool {
            const a = docDialog.at;
            if (!current) return false;
            if (docDialog.kind === "snippet") {
                const sn = d.snippets[current.idx];
                return sn && (sn.title || "") === a.title && (sn.lang || "") === a.lang && (sn.code || "") === a.code;
            }
            if (docDialog.kind === "ref") {
                const section = d.sections[current.sec];
                const ref = section && (section.items || [])[current.item];
                return ref && ref.url === a.url && (ref.title || "") === a.refTitle && (ref.ref || "") === a.ref;
            }
            const c = d.contacts[current.idx];
            return c && (c.name || "") === a.name && (c.role || "") === a.role && (c.mattermost || c.channel || "") === a.mm;
        }
        readonly property bool canSave: docDialog.kind === "snippet"
                                        ? f1.text.trim().length > 0 || codeArea.text.trim().length > 0
                                        : docDialog.kind === "ref" ? f3.text.trim().length > 0
                                        : f1.text.trim().length > 0
        function commit() {
            if (!docDialog.opened || !docDialog.canSave || docDialog.owner !== AppController.activeProfileId) return;
            const d = root._docsForWrite();
            if (!d) return;
            const create = docDialog.isNew || docDialog.saveCopy;
            const a = !create && docDialog.at.catalogKey ? root.catalogItem(docDialog.at.catalogKey) : docDialog.at;
            if (!create && !docDialog.sameEntry(d, a)) {
                docDialog.saveCopy = true;
                return;
            }
            if (docDialog.kind === "snippet") {
                const title = f1.text.trim().length > 0 ? f1.text.trim()
                                                        : Plain.prefix(codeArea.text.trim().split("\n", 1)[0], 60).text;
                root.saveSnippet(create ? -1 : a.idx, title, f2.text.trim(), codeArea.text);
            } else if (docDialog.kind === "ref") {
                const url = root.linkAddress(f3.text);
                if (!url) {
                    docDialog.invalidAddress = true;
                    f3.forceActiveFocus();
                    return;
                }
                if (!root.saveRef(create ? -1 : a.sec, create ? -1 : a.item,
                                  f1.text.trim() || root.hostName(url), f2.text.trim(), url)) return;
            } else {
                root.saveContact(create ? -1 : a.idx, f1.text.trim(), f2.text.trim(), f3.text.trim());
            }
            docDialog.close();
        }
        background: ModalSurface {}
        contentItem: ColumnLayout {
            Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
            Keys.onEscapePressed: docDialog.cancelDraft()
            spacing: Theme.spMd
            Text {
                visible: docDialog.saveCopy
                text: I18n.t("docs.itemChanged")
                wrapMode: Text.Wrap
                Layout.fillWidth: true
                color: Theme.danger
                font.pixelSize: Theme.fsSm
            }
            QQC.TextField {
                id: f1
                objectName: "knowledge-doc-f1"
                Keys.onPressed: event => docDialog.submitFromField(f1, event)
                QQC.ContextMenu.menu: TextEditMenu { editor: f1 }
                Layout.fillWidth: true
                placeholderText: I18n.t(docDialog.kind === "contact" ? "docs.field.name" : "docs.field.title")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                background: FieldFrame {}
                onAccepted: f2.forceActiveFocus()
            }
            QQC.TextField {
                id: f2
                objectName: "knowledge-doc-f2"
                Keys.onPressed: event => docDialog.submitFromField(f2, event)
                QQC.ContextMenu.menu: TextEditMenu { editor: f2 }
                Layout.fillWidth: true
                placeholderText: I18n.t(docDialog.kind === "snippet" ? "docs.field.language"
                                      : docDialog.kind === "ref" ? "docs.linkCode" : "docs.field.role")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: docDialog.kind === "contact" ? Theme.fontUi : Theme.fontMono
                background: FieldFrame {}
                onAccepted: docDialog.kind === "snippet" ? codeArea.forceActiveFocus() : f3.forceActiveFocus()
            }
            QQC.TextField {
                id: f3
                onTextChanged: docDialog.invalidAddress = false
                objectName: "knowledge-doc-f3"
                Keys.onPressed: event => docDialog.submitFromField(f3, event)
                visible: docDialog.kind !== "snippet"
                QQC.ContextMenu.menu: TextEditMenu { editor: f3 }
                Layout.fillWidth: true
                placeholderText: I18n.t(docDialog.kind === "ref" ? "docs.field.url" : "docs.field.mmHandle")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                background: FieldFrame {}
                onAccepted: docDialog.commit()
            }
            Text {
                visible: docDialog.invalidAddress
                text: I18n.t("docs.addressError")
                wrapMode: Text.Wrap
                Layout.fillWidth: true
                color: Theme.danger
                font.pixelSize: Theme.fsSm
            }
            QQC.ScrollView {
                visible: docDialog.kind === "snippet"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: Theme.px(56)
                Layout.preferredHeight: Theme.px(docDialog.compact ? 150 : 260)
                clip: true
                QQC.TextArea {
                    selectByMouse: true
                    id: codeArea
                    objectName: "knowledge-doc-code"
                    QQC.ContextMenu.menu: TextEditMenu { editor: codeArea }
                    placeholderText: I18n.t("docs.field.code")
                    placeholderTextColor: Theme.textDim
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.NoWrap
                    background: FieldFrame {}
                    // Enter is a new line in code; Ctrl+Enter saves.
                    Keys.onPressed: (e) => {
                        if (DesktopKeys.atEdge(codeArea, e)) return;
                        docDialog.submitFromField(codeArea, e);
                    }
                }
            }
        }
        footer: DialogFooter {
            Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
            Keys.onEscapePressed: docDialog.cancelDraft()
            topGap: docDialog.compact ? Theme.spSm : Theme.spMd
            PillButton { text: I18n.t("common.cancel"); onClicked: docDialog.cancelDraft() }
            PillButton {
                objectName: "knowledge-doc-save"
                text: I18n.t(docDialog.saveCopy ? "docs.saveCopy" : "editor.btn.save")
                keyHint: docDialog.width >= Theme.px(410) ? AppController.keyText("Ctrl+Enter") : ""
                primary: true
                enabled: docDialog.canSave
                onClicked: docDialog.commit()
            }
        }
    }

    // A small muted label over a dialog field (X-Dlg-Small): the rename
    // dialog's two fields were bare, the folder one read as a name (A4-11).
    component FieldLabel: Text {
        Layout.bottomMargin: -Theme.spSm
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }

    // Rename and re-file in one place: they are the same edit as far as the
    // reader is concerned — what this note is called and where it lives.
    property var _renamePopup: null
    readonly property Component _renamePopupFactory: QQC.Dialog {
        PopupArrival { popup: renamePopup }
        id: renamePopup
        objectName: "note-rename"
        property string noteId: ""
        focus: true
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(Theme.px(380), QQC.Overlay.overlay)
        height: visible ? Theme.popupHeight(implicitHeaderHeight + implicitFooterHeight + 2 * (padding + spacing)
            + renameViewport.contentHeight, parent) : 0
        // The menu item's "…" is not the dialog's (A4-11).
        title: I18n.t("notes.rename.title")
        header: DialogHeader { text: renamePopup.title }

        // Why Save did nothing: an empty name, a name taken (IDIOT-KNOW-3/13).
        property string error: ""
        // The same name in another folder is allowed, but [[name]] then has
        // two notes to open: said while it is typed, not found out later
        // (A4-10). Already-resolved links will follow their original targets.
        readonly property string elsewhere: {
            const t = titleField.text.trim().toLowerCase();
            if (t.length === 0 || renamePopup.error.length > 0) return "";
            const folder = folderField.text.trim();
            const m = AppController.notes;
            const rT = m.roleOf("title"), rF = m.roleOf("folder"), rI = m.roleOf("id");
            for (let i = 0; i < m.rowCount(); i++) {
                const idx = m.index(i, 0);
                if (String(m.data(idx, rI)) === renamePopup.noteId) continue;
                if (String(m.data(idx, rT) || "").trim().toLowerCase() !== t) continue;
                const f = String(m.data(idx, rF) || "");
                if (f !== folder) return f.length > 0 ? f : I18n.t("notes.rename.noFolder");
            }
            return "";
        }
        function openFor(id, title, folder) {
            renamePopup.noteId = id;
            titleField.text = title;
            folderField.text = folder;
            renamePopup.error = "";
            renameViewport.contentY = 0;
            renamePopup.open();
            titleField.forceActiveFocus();
            titleField.selectAll();
        }

        // The dialog stays open with a word why instead of closing on a
        // name that was not taken.
        function commit() {
            if (!renamePopup.opened) return;
            const title = titleField.text.trim();
            if (title.length === 0) {
                renamePopup.error = I18n.t("notes.rename.err.empty");
            } else if (!AppController.renameAndMoveNote(renamePopup.noteId, title, folderField.text)) {
                renamePopup.error = I18n.t("notes.rename.err.taken").arg(title);
            } else {
                renamePopup.close();
                return;
            }
            titleField.forceActiveFocus();
            titleField.selectAll();
        }

        background: ModalSurface {}

        contentItem: DialogScrollBody {
            id: renameViewport
            scrollInset: Theme.spSm
            FieldLabel { text: I18n.t("notes.rename.name") }
            QQC.TextField {
                id: titleField
                QQC.ContextMenu.menu: TextEditMenu { editor: titleField }
                Accessible.name: I18n.t("notes.rename.name")
                objectName: "note-rename-title"
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                color: Theme.text
                background: FieldFrame {}
                onAccepted: renamePopup.commit()
                onTextChanged: renamePopup.error = ""
            }
            Text {
                objectName: "note-rename-error"
                visible: renamePopup.error.length > 0
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                textFormat: Text.PlainText
                text: renamePopup.error
                color: Theme.danger
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            Text {
                objectName: "note-rename-elsewhere"
                visible: renamePopup.elsewhere.length > 0
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                textFormat: Text.PlainText
                text: I18n.t("notes.rename.warn.elsewhere").arg(renamePopup.elsewhere)
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            FieldLabel { text: I18n.t("notes.rename.folder") }
            QQC.TextField {
                id: folderField
                QQC.ContextMenu.menu: TextEditMenu { editor: folderField }
                Accessible.name: I18n.t("notes.rename.folder")
                objectName: "note-rename-folder"
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                placeholderText: I18n.t("notes.folderPlaceholder")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                background: FieldFrame {}
                onAccepted: renamePopup.commit()
            }
        }

        footer: DialogFooter {
            topGap: Theme.spMd
            PillButton { text: I18n.t("common.cancel"); onClicked: renamePopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); primary: true; solid: Style.fills; onClicked: renamePopup.commit() }
        }
    }
}
