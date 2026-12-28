pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "PopupStack.js" as PopupStack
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
    // "notes": the notes alone. "docs": the pages, snippets, links and
    // contacts (Knowledge is two screens, DG-070 revised).
    property string mode: "notes"
    readonly property bool docs: root.mode === "docs"
    property string docTab: "page"
    readonly property bool links: root.docs && root.docTab === "ref"
    readonly property bool fullList: root.links || (root.docs && root.docTab === "contact")
    signal createPageRequested(string parentId)
    property var collapsedPages: []
    property var collapsedFolders: []
    property var extraFolders: []
    property var folderList: []
    property var pages: []
    property int linkCount: 0
    function _escapeLinkName(s) {
        return String(s || "").replace(/\\(?=[!-\/:-@\[-`{-~]|$)/g, "\\\\").replace(/[#|]/g, "\\$&");
    }
    function toggleFolder(folder) {
        root.collapsedFolders = root.collapsedFolders.includes(folder)
            ? root.collapsedFolders.filter(k => k !== folder)
            : root.collapsedFolders.concat([folder]);
        root.rebuildNow();
    }
    function addFolder(path) {
        const clean = String(path || "").split("/").map(s => s.trim()).filter(s => s.length > 0).join("/");
        if (!clean.length) return;
        const parts = clean.split("/");
        let next = root.extraFolders.slice();
        let acc = "";
        for (const p of parts) {
            acc = acc.length ? acc + "/" + p : p;
            if (!next.includes(acc)) next.push(acc);
        }
        root.extraFolders = next;
        root.rebuildNow();
    }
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
        function visit(p, depth) {
            if (seen[p.id]) return;
            seen[p.id] = true;
            p.depth = depth;
            const subtree = children[p.id] || [];
            p.hasChildren = subtree.length > 0;
            out.push(p);
            for (const c of subtree) visit(c, depth + 1);
        }
        for (const p of children[""] || []) visit(p, 0);
        // An imported page with a missing parent must still be reachable.
        for (const p of all) if (!seen[p.id]) visit(p, 0);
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
        Qt.callLater(root._activeRowItem);
    }
    function togglePage(id) {
        root.collapsedPages = root.collapsedPages.includes(id)
            ? root.collapsedPages.filter(k => k !== id) : root.collapsedPages.concat([id]);
    }
    readonly property var displayRows: {
        if (!root.docs) return root.rows;
        const rows = root.rows.filter(r => r.kind === root.docTab);
        if (root.links) {
            const pinned = rows.filter(r => r.pinned), rest = rows.filter(r => !r.pinned);
            if (pinned.length) pinned.unshift({kind: "header", label: I18n.t("docs.pinGroup"), first: true});
            if (rest.length) rest.unshift({kind: "header", first: !pinned.length,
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
    onModeChanged: rebuildNow()
    // The doc page open in the document, so its row reads as the open one.
    property string openPageId: ""

    // Bumped by the model so the grouping rebuilds.
    property int rev: 0

    signal noteActivated(string id)
    // A note's "Экспорт в .md" (R2-062): where to, then one file.
    function exportNote(id, title) {
        noteExportDialog.noteId = id;
        noteExportDialog.currentFile = "file:///" + (title.replace(/[\\/:*?"<>|]/g, " ").trim() || "note") + ".md";
        noteExportDialog.open();
    }
    FileDialog {
        id: noteExportDialog
        property string noteId: ""
        fileMode: FileDialog.SaveFile
        nameFilters: ["Markdown (*.md)", "All files (*)"]
        defaultSuffix: "md"
        title: I18n.t("notes.menu.export")
        onAccepted: AppController.showToast(AppController.exportNoteToFile(noteExportDialog.noteId, selectedFile)
                                         ? I18n.t("notes.export.done") : I18n.t("notes.export.fail"))
    }
    // After "+": the view puts the cursor in the new note.
    signal noteCreated(string id)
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
        AppController.showToast(I18n.t("docs.toast.copied").arg(what));
    }
    function editItem(kind, data) { docDialog.openFor(kind, data); }

    function _docs() {
        const raw = AppController.docsState || "";
        if (!raw.length) return ({ sections: [], snippets: [], contacts: [] });
        try { return JSON.parse(raw) || ({}); } catch (e) { return ({}); }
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
        const raw = AppController.docsState || "";
        if (!raw.length) return;
        let d;
        try { d = JSON.parse(raw); } catch (e) { return; }
        const sec = (d.sections || [])[sectionIdx];
        const it = sec && (sec.items || [])[itemIdx];
        if (!it) return;
        if (pinned) it.pinned = true;
        else delete it.pinned;
        AppController.docsState = JSON.stringify(d);
    }

    // Snippets are kept in the same catalogue blob; `idx` is the place in its
    // `snippets`, -1 for a new one at the end. Undoable, like the old Docs.
    function _docsForWrite() {
        const raw = AppController.docsState || "";
        let d = ({});
        if (raw.length) {
            try { d = JSON.parse(raw) || ({}); } catch (e) { return null; }
        }
        if (!Array.isArray(d.sections)) d.sections = [];
        if (!Array.isArray(d.snippets)) d.snippets = [];
        if (!Array.isArray(d.contacts)) d.contacts = [];
        return d;
    }
    function _writeDocs(d, toastKey, name) {
        const label = I18n.t(toastKey).arg(name);
        AppController.setDocsStateUndoable(JSON.stringify(d), label);
        AppController.showToast(label);
    }
    function saveSnippet(idx, title, lang, code) {
        const d = root._docsForWrite();
        if (!d) return;
        const isNew = idx < 0 || idx >= d.snippets.length;
        const sn = isNew ? ({}) : d.snippets[idx];
        sn.title = title;
        sn.lang = lang;
        sn.code = code;
        if (isNew) d.snippets.push(sn);
        root._writeDocs(d, isNew ? "docs.toast.snippet.created" : "docs.toast.snippet.saved", title);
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
            if (d.sections.length === 0)
                d.sections.push({ id: "links", title: I18n.t("knowledge.refs"), items: [] });
            if (!Array.isArray(d.sections[0].items)) d.sections[0].items = [];
            it = ({});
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
        const isNew = idx < 0 || idx >= d.contacts.length;
        const c = isNew ? ({}) : d.contacts[idx];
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
    readonly property bool docsDirty: root.linkDirty || (docDialog.visible && docDialog.dirty)
    function snapshotDrafts() {
        return {
            link: root.linkDirty ? [address.text, linkTitle.text] : null,
            dialog: docDialog.dirty ? { kind: docDialog.kind, at: docDialog.at, fields: docDialog.fields() } : null
        };
    }
    function restoreDrafts(state) {
        if (state.link) {
            root.addingLink = true;
            address.text = state.link[0];
            linkTitle.text = state.link[1];
        }
        if (state.dialog) {
            docDialog.openFor(state.dialog.kind, state.dialog.at);
            const fields = JSON.parse(state.dialog.fields);
            f1.text = fields[0];
            f2.text = fields[1];
            f3.text = fields[2];
            codeArea.text = fields[3];
        }
    }
    function resetDrafts() {
        discard.close();
        docDialog.close();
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
        if (url.startsWith("#/wiki/")) return I18n.t("docs.wikiDomain");
        const match = /^https?:\/\/(?:[^\/?#\s]*@)?(\[[^\]]+\]|[^@\/:?#\s]+)(?::\d+)?(?:[\/?#]|$)/i.exec(url);
        return match ? match[1].toLowerCase().replace(/^www\./, "") : "";
    }
    function addLink() {
        if (!root.addingLink) return;
        const raw = address.text.trim();
        const url = /^(?:[a-z][a-z0-9+.-]*:|#\/wiki\/)/i.test(raw) ? raw : "https://" + raw;
        const domain = root.hostName(url);
        if (!domain || /\s/.test(url) || /[\\<>]/.test(url)) {
            linkForm.invalid = true;
            address.forceActiveFocus();
            return;
        }
        if (!root.saveRef(-1, -1, linkTitle.text.trim() || domain, "", url)) return;
        root.closeLinkForm();
        root.setFilter("");
        root.rebuildNow();
        const index = root.displayRows.findIndex(r => r.kind === "ref" && r.url === url);
        if (index >= 0) list.positionViewAtIndex(index, ListView.Contain);
        list.forceActiveFocus();
    }

    color: root.docs && !root.fullList ? Theme.surfaceNav : Theme.bg
    implicitWidth: 260

    function _data(idx, name) {
        const m = AppController.notes;
        const r = m.roleOf(name);
        return r < 0 ? undefined : m.data(idx, r);
    }

    // Flat rows with a `kind`, so one ListView can draw both headers and notes
    // and the keyboard can walk them without a second structure to keep in step.
    function buildRows() {
        const m = AppController.notes;
        const needle = root.filter.trim();
        // The whole body, not the excerpt: a word from the middle of a note
        // has to find it. Asked of the controller, which holds the bodies.
        const hits = needle.length > 0 ? AppController.notesMatching(needle) : null;
        const allowed = ({});
        if (hits) for (let h = 0; h < hits.length; h++) allowed[hits[h]] = true;

        const pinned = [];
        const byFolder = ({});
        const loose = [];
        const rId = m.roleOf("id"), rTitle = m.roleOf("title"), rFolder = m.roleOf("folder");
        const rPinned = m.roleOf("pinned"), rExcerpt = m.roleOf("excerpt"), rCreated = m.roleOf("created");
        for (let i = 0; i < m.rowCount(); i++) {
            const idx = m.index(i, 0);
            const id = String(m.data(idx, rId));
            if (hits && !allowed[id]) continue;
            const note = {
                id:      id,
                title:   String(m.data(idx, rTitle) || ""),
                folder:  String(m.data(idx, rFolder) || ""),
                pinned:  !!m.data(idx, rPinned),
                excerpt: String(m.data(idx, rExcerpt) || ""),
                created: new Date(m.data(idx, rCreated) || 0).getTime() || 0
            };
            if (note.pinned) pinned.push(note);
            else if (note.folder.length > 0) {
                if (!byFolder[note.folder]) byFolder[note.folder] = [];
                byFolder[note.folder].push(note);
            } else loose.push(note);
        }

        const byTitle = function (a, b) {
            return a.title.toLowerCase() < b.title.toLowerCase() ? -1
                 : a.title.toLowerCase() > b.title.toLowerCase() ? 1 : 0;
        };
        // Notes newest first (sheet H2-Knowledge, DG-073): by when they were
        // made, so a note being typed in does not jump to the top.
        const newest = function (a, b) { return b.created - a.created || byTitle(a, b); };
        pinned.sort(byTitle);
        loose.sort(newest);

        // Docs: the reference links, the pages, the snippets (APP-269).
        const q = needle.toLowerCase();
        const has = (s) => q.length === 0 || String(s || "").toLowerCase().indexOf(q) >= 0;
        const docs = root._docs();
        // Pinned references stand in Закреплено (DG-073), the others under
        // Ссылки.
        const refs = [], otherRefs = [];
        let count = 0;
        const secs = docs.sections || [];
        for (let si = 0; si < secs.length; si++) {
            const items = (secs[si] && secs[si].items) || [];
            for (let ii = 0; ii < items.length; ii++) {
                const it = items[ii];
                if (!it || !(it.url || "").length) continue;
                count++;
                const pinnedRef = it.pinned === true;
                if (!has(it.title) && !has(it.ref) && !has(it.desc) && !has(it.url)) continue;
                const r = root._splitRef(it.ref);
                const title = String(it.title || it.ref || it.url);
                (pinnedRef ? refs : otherRefs).push({
                    kind: "ref", tag: r.tag, rest: r.rest, name: title,
                    title: title + (r.rest.length ? " · " + r.rest : ""),
                    url: String(it.url), sec: si, item: ii, pinned: pinnedRef,
                    refTitle: String(it.title || ""), ref: String(it.ref || ""),
                    desc: String(it.desc || "")
                });
            }
        }
        root.linkCount = count;
        const contacts = [];
        // Real people from AppController.people (preserving Mattermost contacts)
        const pm = AppController.people;
        if (pm) {
            const pId = pm.roleOf("id"), pName = pm.roleOf("name"), pRole = pm.roleOf("role"), pColor = pm.roleOf("color");
            for (let pi = 0; pi < pm.rowCount(); pi++) {
                const pidx = pm.index(pi, 0);
                const pname = String(pm.data(pidx, pName) || "");
                const prole = String(pm.data(pidx, pRole) || "");
                if (!has(pname) && !has(prole)) continue;
                const handle = "@" + pname.toLowerCase().replace(/\s+/g, ".");
                contacts.push({
                    kind: "contact", tag: "", idx: -1, personId: String(pm.data(pidx, pId) || ""),
                    readOnly: true,
                    title: pname + (prole ? " · " + prole : ""),
                    handle: handle, name: pname, role: prole, mm: handle,
                    color: String(pm.data(pidx, pColor) || "")
                });
            }
        }
        const cs = docs.contacts || [];
        for (let ci = 0; ci < cs.length; ci++) {
            const c = cs[ci];
            if (!c || (!has(c.name) && !has(c.role) && !has(c.channel) && !has(c.mattermost))) continue;
            const handle = String(c.mattermost || c.channel || c.name || "");
            contacts.push({ kind: "contact", tag: "", idx: ci, readOnly: false,
                            title: String(c.name || "") + (c.role ? " · " + c.role : ""),
                            handle: handle, name: String(c.name || ""), role: String(c.role || ""),
                            mm: String(c.mattermost || c.channel || "") });
        }
        const pages = [];
        if (root.mode === "docs") {
            const tree = root._pageTree();
            if (JSON.stringify(root.pages) !== JSON.stringify(tree)) root.pages = tree;
            const pageHits = needle.length ? new Set(AppController.docPagesMatching(needle)) : null;
            for (const p of tree) {
                if (pageHits && !pageHits.has(p.id)) continue;
                pages.push(Object.assign({ kind: "page", title: p.name }, p));
            }
        }
        const snippets = [];
        const allSnippets = docs.snippets || [];
        for (let si = 0; si < allSnippets.length; si++) {
            const sn = allSnippets[si];
            if (!sn || (!has(sn.title) && !has(sn.code))) continue;
            snippets.push({ kind: "snippet", idx: si, tag: String(sn.lang || "txt"), lang: String(sn.lang || ""),
                            title: String(sn.title || ""), code: String(sn.code || "") });
        }

        const rows = [];
        // mode, not docs: this runs from onModeChanged, before docs is new.
        if (root.mode !== "docs") {
            if (pinned.length > 0) {
                rows.push({ kind: "header", label: I18n.t("notes.pinned"), depth: 0 });
                for (const n of pinned) rows.push({ kind: "note", note: n, inPinnedSection: true, depth: 0 });
            }
            // Build nested collapsible folder tree (like _pageTree()) from all
            // folder paths (plus any user-created empty folders).
            const allFolderSet = Object.create(null);
            for (const f of Object.keys(byFolder)) allFolderSet[f] = true;
            for (const f of root.extraFolders) allFolderSet[f] = true;
            const folderNodes = Object.create(null);
            const ensureNode = (path) => {
                if (folderNodes[path]) return folderNodes[path];
                const slash = path.lastIndexOf("/");
                const parent = slash > 0 ? path.substring(0, slash) : "";
                const name = slash > 0 ? path.substring(slash + 1) : path;
                const node = { path: path, name: name, parent: parent, children: [], notes: [] };
                folderNodes[path] = node;
                if (parent.length > 0) {
                    const pnode = ensureNode(parent);
                    if (!pnode.children.includes(path)) pnode.children.push(path);
                }
                return node;
            };
            for (const f of Object.keys(allFolderSet)) {
                const node = ensureNode(f);
                if (byFolder[f]) node.notes = byFolder[f].slice().sort(newest);
            }
            const knownFolders = Object.keys(folderNodes).sort();
            if (JSON.stringify(root.folderList) !== JSON.stringify(knownFolders)) root.folderList = knownFolders;
            const searching = needle.length > 0;
            const emitFolder = (path, depth) => {
                const node = folderNodes[path];
                const collapsed = !searching && root.collapsedFolders.includes(path);
                let totalNotes = node.notes.length;
                const countSub = (p) => {
                    let s = folderNodes[p].notes.length;
                    for (const ch of folderNodes[p].children) s += countSub(ch);
                    return s;
                };
                for (const ch of node.children) totalNotes += countSub(ch);
                rows.push({
                    kind: "header",
                    label: node.name,
                    folder: path,
                    depth: depth,
                    collapsible: true,
                    collapsed: collapsed,
                    count: totalNotes
                });
                if (collapsed) return;
                const sortedKids = node.children.slice().sort();
                for (const ch of sortedKids) emitFolder(ch, depth + 1);
                for (const n of node.notes) rows.push({ kind: "note", note: n, depth: depth + 1 });
            };
            const roots = knownFolders.filter(p => folderNodes[p].parent.length === 0);
            for (const r of roots) emitFolder(r, 0);
            if (loose.length > 0) {
                rows.push({ kind: "header", label: I18n.t("notes.other"), folder: "", depth: 0 });
                for (const n of loose) rows.push({ kind: "note", note: n, depth: 0 });
            }
            if (rows.length > 0) rows[0].first = true;
            return rows;
        }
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
    property string _rowsKey: ""
    property bool _rebuildQueued: false
    function rebuildNow() {
        root._rebuildQueued = false;
        const next = root.buildRows();
        const key = JSON.stringify(next);
        if (key === root._rowsKey) return;
        const y = list.contentY;
        root._rowsKey = key;
        root.rows = next;
        list.contentY = Math.max(0, Math.min(y, list.contentHeight - list.height));
    }
    function scheduleRebuild() {
        if (root._rebuildQueued) return;
        root._rebuildQueued = true;
        Qt.callLater(root.rebuildNow);
    }
    onFilterChanged: rebuildNow()
    Component.onCompleted: rebuildNow()
    Connections {
        target: I18n
        function onLangChanged() { root.rebuildNow() }
    }

    // The filter, set from outside: a #tag clicked in a note lists the notes
    // carrying it.
    function setFilter(text) {
        filterField.text = text;
        root.filter = text;
    }
    // F2: the rename dialog for the open note, wherever the focus is.
    function renameActive() {
        const m = AppController.notes;
        const row = m.indexOfId(AppController.activeNoteId);
        if (row < 0) return;
        const idx = m.index(row, 0);
        renamePopup.openFor(AppController.activeNoteId, String(m.data(idx, m.roleOf("title")) || ""),
                            String(m.data(idx, m.roleOf("folder")) || ""));
    }
    // F2 over a doc page renames the page, not the note behind it
    // (IDIOT-KNOW-4).
    function renamePage(id) {
        const m = AppController.docPages;
        const row = m.indexOfId(id);
        if (row < 0) return;
        pageRenamePopup.openFor(id, String(m.data(m.index(row, 0), m.roleOf("title")) || ""));
    }
    function takeFocus() { list.forceActiveFocus(); }
    // What the keyboard's delete would take: the doc page open in the
    // document ("page"), else the open note ("note"), else nothing ("").
    function deleteTargetKind() {
        if (root.docs && root.docTab !== "page") return "";
        if (root.openPageId.length > 0) return AppController.docPages.indexOfId(root.openPageId) >= 0 ? "page" : "";
        if (root.docs) return "";
        return AppController.activeNoteId.length > 0 && AppController.notes.indexOfId(AppController.activeNoteId) >= 0 ? "note" : "";
    }
    // Deletes it; the list keeps the keyboard on the row that takes its place.
    function deleteCurrent() {
        const kind = root.deleteTargetKind();
        if (kind === "") return;
        root._reclaim = true;
        if (kind === "page") AppController.deleteDocPage(root.openPageId);
        else AppController.deleteNote(AppController.activeNoteId);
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
        if (!root.docs) { root.editRequested(); return; }
        const selected = root.displayRows[list.currentIndex];
        if (selected && selected.kind !== "header") root.openDocRow(selected);
        else root._openFirstHit();
    }

    // The ids on screen, in order, so a caller can step through them.
    function visibleIds() {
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
        for (let i = 0; i < root.rows.length; i++) {
            const r = root.rows[i];
            if (r.kind !== "note" || r.note.id !== AppController.activeNoteId) continue;
            list.positionViewAtIndex(i, ListView.Contain);
            const loader = list.itemAtIndex(i) as Loader;
            return loader ? loader.item : null;
        }
        return null;
    }

    function _openFirstHit() {
        if (root.docs) {
            root.openDocRow(root.displayRows.find(r => r.kind !== "header"));
            return;
        }
        const ids = root.visibleIds();
        if (ids.length === 0) return;
        if (ids.indexOf(AppController.activeNoteId) < 0 || root.openPageId.length > 0) root.noteActivated(ids[0]);
        root.editRequested();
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
    function step(delta) {
        if (root.docs) {
            if (delta === 0) return;
            let i = list.currentIndex + delta;
            while (root.displayRows[i] && root.displayRows[i].kind === "header") i += delta;
            if (!root.displayRows[i]) return;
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
        function onDocsStateChanged() { root.scheduleRebuild() }
    }
    Connections {
        target: AppController.people
        function onRowsInserted() { if (root.docs) root.scheduleRebuild() }
        function onRowsRemoved()  { if (root.docs) root.scheduleRebuild() }
        function onDataChanged()  { if (root.docs) root.scheduleRebuild() }
        function onModelReset()   { if (root.docs) root.scheduleRebuild() }
    }
    Connections {
        target: AppController.docPages
        function onRowsInserted() { root.scheduleRebuild() }
        function onRowsRemoved()  { root.scheduleRebuild() }
        function onDataChanged()  { root.scheduleRebuild() }
        function onModelReset()   { root.scheduleRebuild() }
    }
    // The labels in notes (APP-320), as chips that filter by the tag: read
    // a moment after the notes change, never from the row build.
    property int _tagRev: 0
    readonly property var tagChips: root._tagRev >= 0 && !root.docs ? AppController.noteTagCounts().slice(0, 12) : []
    Timer { id: tagTimer; interval: 400; onTriggered: root._tagRev++ }
    Connections {
        target: AppController.notes
        function onRowsInserted() { tagTimer.restart() }
        function onRowsRemoved() { tagTimer.restart() }
        function onDataChanged() { tagTimer.restart() }
        function onModelReset() { tagTimer.restart() }
    }
    Connections {
        target: AppController
        function onNotesStateChanged() { tagTimer.restart() }
    }
    Connections {
        target: AppController.notes
        function onRowsInserted() { root.scheduleRebuild() }
        function onRowsRemoved()  { root.scheduleRebuild() }
        function onDataChanged()  { root.scheduleRebuild() }
        function onModelReset()   { root.scheduleRebuild() }
    }
    Rectangle {
        visible: !root.fullList
        anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
        width: 1; color: Theme.border
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.fullList ? Theme.px(22) : Theme.spLg
        anchors.topMargin: root.docs ? Theme.sp2xl : Theme.spLg
        spacing: Theme.spMd

        RowLayout {
            Layout.fillWidth: true
            visible: !root.docs
            spacing: Theme.spSm
            Layout.topMargin: Style.quiet ? Theme.px(18) : Theme.spXs
            Text {
                objectName: "knowledge-title"
                textFormat: Text.PlainText
                text: I18n.t(root.docs ? "siderail.docs" : "siderail.notes")
                color: Theme.text
                font.family: Theme.fontDisplay
                font.pixelSize: Style.quiet ? Theme.fsXl : Theme.px(18)  // sheet H2-Knowledge: 18px (R4-066)
                font.weight: Theme.fwHeading
                Layout.fillWidth: true
            }
            // "Импорт ▾": a table from a file or the clipboard, text as a
            // note, a Markdown folder (dogfood 2026-10-23 #9, Import.dc.html).
            Rectangle {
                objectName: "notes-import"
                visible: !root.docs
                implicitWidth: importMenuLabel.implicitWidth + 2 * Theme.spMd
                implicitHeight: Theme.px(26)
                radius: Theme.radiusSm
                color: importMenuCA.hovered || importMenu.opened ? Theme.panel3 : (Style.quiet ? "transparent" : Theme.panel2)
                border.color: Style.quiet ? "transparent" : Theme.border
                border.width: 1
                Text {
                    id: importMenuLabel
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: I18n.t("notes.import") + " ▾"
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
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
            // "New Folder" button in Notes mode.
            Rectangle {
                visible: !root.docs
                implicitWidth: Theme.px(26); implicitHeight: Theme.px(26); radius: Theme.radiusSm
                color: newFolderMA.hovered ? Theme.panel3 : (Style.quiet ? "transparent" : Theme.panel2)
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                border.color: Style.quiet ? "transparent" : Theme.border
                border.width: 1
                Text {
                    anchors.centerIn: parent
                    text: "▸+"
                    font.pixelSize: Theme.fsXs
                    color: Style.quiet ? Theme.textMuted : Theme.text
                }
                ClickArea {
                    id: newFolderMA
                    objectName: "notes-new-folder"
                    label: I18n.t("notes.folder.new")
                    onActivated: newFolderPopup.openNew("")
                }
            }
            // Bold: a framed "+"; quiet: the mark alone (sheets H2/Q-Knowledge).
            Rectangle {
                objectName: "note-new"
                implicitWidth: Theme.px(26); implicitHeight: Theme.px(26); radius: Theme.radiusSm
                color: newMA.hovered ? Theme.panel3 : (Style.quiet ? "transparent" : Theme.panel2)
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                border.color: Style.quiet ? "transparent" : Theme.border
                border.width: 1
                PlusGlyph {
                    anchors.centerIn: parent
                    size: Theme.px(9)
                    color: Style.quiet ? Theme.textMuted : Theme.text
                }
                ClickArea {
                    id: newMA
                    objectName: "notes-new"
                    label: I18n.t("notes.newNote")
                    shortcutId: "notes.new"
                    onActivated: {
                        const id = AppController.newNote();
                        root.noteActivated(id);
                        root.noteCreated(id);
                    }
                }
            }
        }

        PillButton {
            objectName: "knowledge-new-snippet"
            visible: root.docs && root.docTab === "snippet"
            text: I18n.t("knowledge.snippet.new")
            onClicked: docDialog.openFor("snippet", ({ idx: -1 }))
        }
        PillButton {
            objectName: "knowledge-new-contact"
            visible: root.docs && root.docTab === "contact"
            text: I18n.t("knowledge.contact.new")
            onClicked: docDialog.openFor("contact", ({ idx: -1 }))
        }

        Rectangle {
            id: linkForm
            objectName: "docs-link-form"
            visible: root.docs && root.docTab === "ref" && root.addingLink
            property bool invalid: false
            Layout.fillWidth: true
            implicitHeight: linkFields.implicitHeight + 2 * Theme.sp2xl
            color: Theme.surfaceNav
            radius: Theme.radiusMd
            Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
            Keys.onEscapePressed: root.cancelLink()
            ColumnLayout {
                id: linkFields
                anchors.fill: parent
                anchors.margins: Theme.sp2xl
                spacing: Theme.spLg
                Text {
                    text: I18n.t("docs.addLink")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                }
                GridLayout {
                    Layout.fillWidth: true
                    columns: linkForm.width < Theme.px(540) ? 1 : 2
                    columnSpacing: Theme.spXl
                    rowSpacing: Theme.spMd
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 13
                        FieldLabel { text: I18n.t("md.link.address") }
                        QQC.TextField {
                            id: address
                            objectName: "docs-link-address"
                            Layout.fillWidth: true
                            QQC.ContextMenu.menu: TextEditMenu { editor: address }
                            Accessible.name: I18n.t("md.link.address")
                            placeholderText: "https://…"
                            placeholderTextColor: Theme.textDim
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            padding: Theme.spMd
                            background: FieldFrame {}
                            onTextChanged: linkForm.invalid = false
                            onAccepted: root.addLink()
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 10
                        FieldLabel { text: I18n.t("docs.linkName") }
                        QQC.TextField {
                            id: linkTitle
                            objectName: "docs-link-title"
                            Layout.fillWidth: true
                            QQC.ContextMenu.menu: TextEditMenu { editor: linkTitle }
                            Accessible.name: I18n.t("docs.linkName")
                            placeholderText: I18n.t("docs.linkNamePlaceholder")
                            placeholderTextColor: Theme.textDim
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
                        text: I18n.t("common.add")
                        primary: true
                        onClicked: root.addLink()
                    }
                }
            }
        }

        QQC.TextField {
            id: filterField
            QQC.ContextMenu.menu: TextEditMenu { editor: filterField }
            objectName: "note-filter"
            Layout.fillWidth: true
            Layout.maximumWidth: root.fullList ? Theme.px(360) : Infinity
            Layout.bottomMargin: root.docs ? Theme.spSm : 0
            Accessible.name: placeholderText
            placeholderText: root.links ? I18n.t("docs.linkSearch")
                           : root.docs ? I18n.t(root.docTab === "page" ? "docs.pageSearch" : "knowledge.docs.filter")
                           : I18n.t(Style.quiet ? "notes.filter.short" : "notes.filter")
            placeholderTextColor: Theme.textDim
            color: Theme.text
            font.pixelSize: Theme.fsSm
            leftPadding: root.docs ? Theme.px(34) : Style.quiet ? 0 : Theme.spMd
            Icon {
                visible: root.docs
                anchors.left: parent.left
                anchors.leftMargin: Theme.spLg
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                color: Theme.textDim
                size: Theme.px(15)
            }
            // Quiet: a line under the words, no box.
            background: Item {
                implicitHeight: Theme.px(root.docs ? 34 : 30)
                FieldFrame { anchors.fill: parent; visible: !Style.quiet || root.docs; control: filterField }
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
                if (filterField.text.length > 0) root.setFilter("");
                else root.documentRequested();
                event.accepted = true;
            }
            Keys.onReturnPressed: (event) => { root._openFirstHit(); event.accepted = true; }
            Keys.onEnterPressed: (event) => { root._openFirstHit(); event.accepted = true; }
            Keys.onDownPressed: (event) => { root.focusList(); event.accepted = true; }
        }

        // "#личное  #hr  #работа": a click shows the notes with that label,
        // a second one shows all again (APP-320).
        Flow {
            objectName: "notes-tag-chips"
            visible: root.tagChips.length > 0
            Layout.fillWidth: true
            spacing: Theme.spXs
            Repeater {
                model: root.tagChips
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    readonly property bool active: root.filter.trim().toLowerCase() === "#" + chip.modelData.id
                    objectName: "notes-tag-" + chip.modelData.id
                    implicitWidth: chipText.implicitWidth + 2 * Theme.spSm
                    implicitHeight: Theme.px(22)
                    radius: height / 2
                    color: chip.active ? Theme.accentSoft : chipCA.hovered ? Theme.panel3 : "transparent"
                    border.width: 1
                    border.color: chip.active ? Theme.accent : Theme.border
                    Text {
                        id: chipText
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: "#" + chip.modelData.id
                        color: chip.active ? Theme.accentStrong : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    ClickArea {
                        id: chipCA
                        label: chipText.text
                        tip: I18n.count(chip.modelData.count, "notes.tag.count")
                        checkable: true
                        checked: chip.active
                        onActivated: root.setFilter(chip.active ? "" : "#" + chip.modelData.id)
                    }
                }
            }
        }

        EmptyState {
            objectName: "notes-empty"
            // No notes, even with pinned links and snippets listed (R3-134).
            visible: root.displayRows.length === 0 && !(root.docs && root.docTab === "page" && !root.filter)
            Layout.fillWidth: true
            Layout.topMargin: Theme.sp2xl
            title: root.docs ? I18n.t(root.filter.length ? "docs.noPageMatches" : root.links ? "docs.noLinks"
                                     : root.docTab === "contact" ? "docs.noContacts" : "docs.noSnippets")
                 : I18n.t(root.filter.length ? "notes.noMatches" : "notes.empty")
            line: root.docs ? "" : root.filter.length > 0 ? I18n.t("notes.noMatches.hint")
                : I18n.t("notes.empty.line").arg(AppController.shortcutText("notes.new"))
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
            QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }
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
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                    const selected = list.currentItem as Loader;
                    const r = root.docs && selected ? selected.item : root._activeRowItem();
                    if (r && r.openMenu) r.openMenu();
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
                               : modelData.kind === "note" ? noteRow : docRow
                onLoaded: item.rowData = modelData
            }

            Component {
                id: headerRow
                Item {
                    id: headerItem
                    property var rowData: ({})
                    readonly property bool isFolder: (headerItem.rowData.folder || "").length > 0
                    readonly property bool isCollapsible: headerItem.rowData.collapsible === true
                    readonly property int depth: headerItem.rowData.depth || 0
                    height: headerItem.rowData.first ? Theme.px(30) : Theme.px(36)
                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: headerItem.depth * Theme.px(12)
                        radius: Theme.radiusSm
                        color: folderDrop.containsDrag ? Theme.accentSoft : "transparent"
                        border.color: folderDrop.containsDrag ? Theme.accent : "transparent"
                        border.width: 1
                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: Theme.spSm
                            anchors.rightMargin: Theme.spSm
                            anchors.bottomMargin: Theme.spSm
                            spacing: Theme.spXs
                            Text {
                                visible: headerItem.isCollapsible
                                text: headerItem.rowData.collapsed ? "▸" : "▾"
                                color: Theme.textDim
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: headerItem.rowData.label || ""
                                color: headerItem.isFolder ? Theme.textMuted : Theme.textDim
                                font.pixelSize: Theme.fsXs
                                font.weight: headerItem.isFolder ? Theme.fwTitle : Theme.fwBody
                                elide: Text.ElideRight
                            }
                            Text {
                                visible: headerItem.isFolder && (headerItem.rowData.count || 0) > 0
                                textFormat: Text.PlainText
                                text: String(headerItem.rowData.count || 0)
                                color: Theme.textDim
                                font.pixelSize: Theme.fsXs
                                font.features: Theme.tabularNums
                            }
                        }
                    }
                    // Drop a note onto a folder header to move it there.
                    DropArea {
                        id: folderDrop
                        objectName: "folder-drop-" + (headerItem.rowData.folder || "root")
                        anchors.fill: parent
                        keys: ["heap-note"]
                        enabled: !root.docs && headerItem.rowData.folder !== undefined
                        onEntered: (drag) => {
                            drag.accepted = drag.source === dragGhost && dragGhost.noteId.length > 0;
                            if (drag.accepted) dragGhost.overTitle = headerItem.rowData.folder || I18n.t("notes.other");
                        }
                        onExited: {
                            const lbl = headerItem.rowData.folder || I18n.t("notes.other");
                            if (dragGhost.overTitle === lbl) dragGhost.overTitle = "";
                        }
                        onDropped: (drop) => {
                            if (drop.source !== dragGhost || !dragGhost.noteId.length) return;
                            drop.accept();
                            AppController.moveNoteToFolder(dragGhost.noteId, headerItem.rowData.folder || "");
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: headerItem.isFolder || headerItem.isCollapsible
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: headerItem.isCollapsible ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton && headerItem.isFolder) folderMenu.popup();
                            else if (mouse.button === Qt.LeftButton && headerItem.isCollapsible) root.toggleFolder(headerItem.rowData.folder);
                        }
                    }
                    AppMenu {
                        id: folderMenu
                        AppMenuItem {
                            text: I18n.t("notes.folder.rename")
                            onTriggered: folderPopup.openFor(headerItem.rowData.folder)
                        }
                        AppMenuItem {
                            text: I18n.t("notes.folder.newSubfolder")
                            onTriggered: newFolderPopup.openNew(headerItem.rowData.folder)
                        }
                        AppMenuSeparator {}
                        AppMenuItem {
                            text: I18n.t("notes.folder.remove")
                            danger: true
                            onTriggered: {
                                root.extraFolders = root.extraFolders.filter(f => f !== headerItem.rowData.folder && !f.startsWith(headerItem.rowData.folder + "/"));
                                AppController.removeNoteFolder(headerItem.rowData.folder);
                            }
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
                    height: Theme.px(link ? 60 : 36)
                    radius: Theme.radiusMd
                    color: current ? Theme.accentSoft : drowCA.hovered ? Theme.panel2 : "transparent"
                    function openMenu() { docMenu.popup(drow, Theme.spXl, drow.height / 2); }
                    FocusRing {
                        visible: list.activeFocus && list.currentItem === drow.parent
                        anchors.margins: Theme.spXs
                    }
                    Rectangle {
                        visible: drow.link
                        anchors.bottom: parent.bottom
                        width: parent.width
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
                        Icon {
                            visible: !(drow.link && drow.width < Theme.px(410))
                            name: drow.link ? "link" : drow.rowData.kind === "contact" ? "person" : "doc"
                            size: Theme.px(16)
                            color: drow.current ? Theme.accentStrong : Theme.textDim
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
                            columns: drow.narrow ? 1 : 2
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
                                color: drow.current ? Theme.accentStrong : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: drow.link ? Theme.fsMd : Theme.fsSm
                                font.weight: drow.current || drow.link ? Theme.fwTitle : Theme.fwBody
                            }
                            Text {
                                objectName: "docs-link-host"
                                visible: drow.link
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 2
                                text: drow.link ? root.hostName(drow.rowData.url) || drow.rowData.url : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                color: Theme.textDim
                            }
                        }
                        Row {
                            visible: drow.link
                            spacing: Theme.spXs
                            LinkAction {
                                objectName: "docs-link-pin"
                                glyph: "star"
                                label: I18n.t(drow.rowData.pinned ? "notes.unpin" : "notes.pin")
                                highlighted: !!drow.rowData.pinned
                                onActivated: root.setRefPinned(drow.rowData.sec, drow.rowData.item, !drow.rowData.pinned)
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
                                label: I18n.t("md.link.web.open")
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
                        label: drow.rowData.title || ""
                        // The name is written on the row: a tip only when it is
                        // cut. It hung over "Pinned" on arrival (EYE-19).
                        showTip: drowTitle.truncated || drow.link
                        tip: drow.link ? drow.rowData.url : ""
                        role: drow.link ? Accessible.Link : Accessible.ListItem
                        onActivated: {
                            const r = drow.rowData;
                            if (r.kind === "ref") refOpen.restart();
                            else root.openDocRow(r);
                        }
                        onDoubleActivated: {
                            refOpen.stop();
                            // The contact's first click copied it already.
                            if (drow.rowData.kind !== "contact") root.copyItem(drow.rowData);
                        }
                    }
                    Timer {
                        id: refOpen
                        interval: Qt.styleHints.mouseDoubleClickInterval
                        onTriggered: root.refActivated(drow.rowData.url)
                    }
                    // Right-click: pin a reference, rename or delete a page,
                    // edit or delete a snippet, a link or a contact.
                    MouseArea {
                        anchors.fill: parent
                        enabled: drow.rowData.kind !== undefined
                        acceptedButtons: Qt.RightButton
                        onClicked: docMenu.popup()
                    }
                    AppMenu {
                        id: docMenu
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
                            onTriggered: root.setRefPinned(drow.rowData.sec, drow.rowData.item, !drow.rowData.pinned)
                        }
                        AppMenuItem {
                            objectName: "docs-new-child"
                            visible: drow.page
                            height: visible ? implicitHeight : 0
                            text: I18n.t("docs.newSubpage")
                            onTriggered: root.createPageRequested(drow.rowData.id)
                        }
                        AppMenuItem {
                            visible: drow.rowData.kind === "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t("notes.rename")
                            onTriggered: pageRenamePopup.openFor(drow.rowData.id, drow.rowData.name || "")
                        }
                        AppMenuItem {
                            visible: drow.rowData.kind === "page"
                            height: visible ? implicitHeight : 0
                            text: I18n.t(drow.rowData.hasChildren ? "docs.deletePageTree" : "common.delete")
                            danger: true
                            onTriggered: AppController.deleteDocPage(drow.rowData.id)
                        }
                        AppMenuItem {
                            objectName: "knowledge-item-edit"
                            visible: drow.rowData.kind !== "page" && !drow.rowData.readOnly
                            height: visible ? implicitHeight : 0
                            text: I18n.t("knowledge.edit")
                            onTriggered: docDialog.openFor(drow.rowData.kind, drow.rowData)
                        }
                        AppMenuItem {
                            objectName: "knowledge-item-delete"
                            visible: drow.rowData.kind !== "page" && !drow.rowData.readOnly
                            height: visible ? implicitHeight : 0
                            text: I18n.t("common.delete")
                            danger: true
                            onTriggered: {
                                const r = drow.rowData;
                                if (r.kind === "snippet") root.deleteSnippet(r.idx);
                                else if (r.kind === "ref") root.deleteRef(r.sec, r.item);
                                else if (r.kind === "contact") root.deleteContact(r.idx);
                            }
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
                    height: Theme.px(30)
                    radius: Theme.radiusMd
                    // A doc page open in the document is the current row instead.
                    readonly property bool current: row.note.id === AppController.activeNoteId && root.openPageId.length === 0
                    color: rowMA.containsMouse ? Theme.panel2 : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Accessible.role: Accessible.ListItem
                    Accessible.name: row.note.title || ""
                    readonly property alias menu: rowMenu
                    // The row sits in a Loader, the ListView's delegate.
                    readonly property bool listFocused: !!row.parent && !!row.parent.ListView.view
                                                        && row.parent.ListView.view.activeFocus
                    function openMenu() { rowMenu.popup(row, Theme.spXl, row.height / 2); }
                    FocusRing {
                        anchors.margins: 0
                        radius: row.radius
                        visible: row.current && row.listFocused
                        z: 10
                    }


                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                        anchors.topMargin: Theme.spXs; anchors.bottomMargin: Theme.spXs
                        spacing: 0
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                id: noteTitleTxt
                                textFormat: Text.PlainText
                                text: row.note.title || ""
                                color: Theme.text
                                font.pixelSize: Theme.fsSm
                                font.weight: row.current ? Theme.fwHeading : Theme.fwBody
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                CursorBar {
                                    shown: row.current
                                    anchors.left: parent.left
                                    anchors.top: parent.bottom
                                }
                            }
                            KeyHint {
                                objectName: "note-step-hint"
                                always: true
                                keys: !root.stepHints || !row.note.id ? ""
                                      : row.note.id === root._stepNeighbours.prev ? AppController.shortcutText("notes.prev.alt")
                                      : row.note.id === root._stepNeighbours.next ? AppController.shortcutText("notes.next.alt") : ""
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
                            textFormat: Text.PlainText
                            text: row.note.excerpt || ""
                            // textMuted on the selected row: textDim on the 14%
                            // accent tint fell to 3.3:1 (design audit DES-21).
                            color: row.current ? Theme.textMuted : Theme.textDim
                            font.pixelSize: Theme.fsXs
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                            // One line per note in Knowledge (sheet H2-Knowledge).
                            visible: false
                        }
                    }

                    MouseArea {
                        id: rowMA
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.PointingHandCursor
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
                            if (mouse.button === Qt.RightButton) rowMenu.popup();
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
                            if (drag.accepted) dragGhost.overTitle = row.note.folder || I18n.t("notes.other");
                        }
                        onExited: {
                            const lbl = row.note.folder || I18n.t("notes.other");
                            if (dragGhost.overTitle === lbl) dragGhost.overTitle = "";
                        }
                        onDropped: (drop) => {
                            if (drop.source !== dragGhost || dragGhost.noteId === row.note.id) return;
                            drop.accept();
                            // Drag-and-drop moves the note into the target's folder
                            // instead of destructively merging note bodies.
                            AppController.moveNoteToFolder(dragGhost.noteId, row.note.folder || "");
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
                    AppMenu {
                        id: rowMenu
                        objectName: "note-row-menu"
                        AppMenuHeader {
                            text: I18n.t("notes.menu.header").arg(row.note.title || "")
                        }
                        AppMenuItem {
                            objectName: "note-menu-open"
                            text: I18n.t("notes.menu.open")
                            keyText: "↵"
                            onTriggered: root.noteActivated(row.note.id)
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
                            onTriggered: renamePopup.openFor(row.note.id, row.note.title, row.note.folder)
                        }
                        AppMenuItem {
                            objectName: "note-menu-copy-link"
                            text: I18n.t("notes.menu.copyLink")
                            onTriggered: {
                                AppController.copyToClipboard("[[" + root._escapeLinkName(row.note.title || "") + "]]");
                                AppController.showToast(I18n.t("md.link.copied"));
                            }
                        }
                        AppMenuItem {
                            objectName: "note-menu-merge"
                            text: I18n.t("notes.menu.mergeInto")
                            onTriggered: mergeDialog.openFor(row.note.id, row.note.title || "")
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

    QQC.Dialog {
        PopupArrival { popup: folderPopup }
        id: folderPopup
        objectName: "note-folder-rename"
        property string folder: ""
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(380, QQC.Overlay.overlay)
        title: I18n.t("notes.folder.rename")

        function openFor(folder) {
            folderPopup.folder = folder;
            folderName.text = folder;
            folderPopup.open();
            folderName.forceActiveFocus();
            folderName.selectAll();
        }
        function commit() {
            AppController.renameNoteFolder(folderPopup.folder, folderName.text);
            folderPopup.close();
        }

        background: ModalSurface {}
        contentItem: QQC.TextField {
            id: folderName
            objectName: "note-folder-name"
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            background: FieldFrame {}
            onAccepted: folderPopup.commit()
        }
        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: folderPopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); primary: true; onClicked: folderPopup.commit() }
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

    // F2 and the page menu rename the selected page.
    QQC.Dialog {
        PopupArrival { popup: pageRenamePopup }
        id: pageRenamePopup
        objectName: "knowledge-page-rename"
        property string pageId: ""
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(380, QQC.Overlay.overlay)
        title: I18n.t("notes.rename")
        function openFor(id, title) {
            pageRenamePopup.pageId = id;
            pageName.text = title;
            pageRenamePopup.open();
            pageName.forceActiveFocus();
            pageName.selectAll();
        }
        function commit() {
            if (pageName.text.trim().length > 0) AppController.renameDocPage(pageRenamePopup.pageId, pageName.text.trim());
            pageRenamePopup.close();
        }
        background: ModalSurface {}
        contentItem: QQC.TextField {
            id: pageName
            color: Theme.text
            background: FieldFrame {}
            onAccepted: pageRenamePopup.commit()
        }
        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: pageRenamePopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); primary: true; onClicked: pageRenamePopup.commit() }
        }
    }

    // A snippet (title, language, code), a link (title, ref, URL) or a
    // contact (name, role, Mattermost handle): new or edited, one dialog.
    QQC.Dialog {
        PopupArrival { popup: docDialog }
        id: docDialog
        objectName: "knowledge-doc-dialog"
        property string initialFields: ""
        function fields() { return JSON.stringify([f1.text, f2.text, f3.text, codeArea.text]); }
        readonly property bool dirty: docDialog.visible && docDialog.fields() !== docDialog.initialFields
        function cancelDraft() {
            if (docDialog.dirty) discard.ask(() => docDialog.close());
            else docDialog.close();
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
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(520, QQC.Overlay.overlay)
        title: I18n.t("knowledge." + docDialog.kind + (docDialog.isNew ? ".new" : ".edit"))
        function openFor(kind, data) {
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
        readonly property bool canSave: docDialog.kind === "snippet"
                                        ? f1.text.trim().length > 0 || codeArea.text.trim().length > 0
                                        : docDialog.kind === "ref" ? f3.text.trim().length > 0
                                        : f1.text.trim().length > 0
        function commit() {
            if (!docDialog.opened || !docDialog.canSave || !root._docsForWrite()) return;
            const a = docDialog.at;
            if (docDialog.kind === "snippet") {
                const title = f1.text.trim().length > 0 ? f1.text.trim()
                                                        : codeArea.text.trim().split("\n")[0].slice(0, 60);
                root.saveSnippet(docDialog.isNew ? -1 : a.idx, title, f2.text.trim(), codeArea.text);
            } else if (docDialog.kind === "ref") {
                root.saveRef(docDialog.isNew ? -1 : a.sec, docDialog.isNew ? -1 : a.item,
                             f1.text.trim(), f2.text.trim(), f3.text.trim());
            } else {
                root.saveContact(docDialog.isNew ? -1 : a.idx, f1.text.trim(), f2.text.trim(), f3.text.trim());
            }
            docDialog.close();
        }
        background: ModalSurface {}
        contentItem: ColumnLayout {
            Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
            Keys.onEscapePressed: docDialog.cancelDraft()
            spacing: Theme.spMd
            QQC.TextField {
                id: f1
                objectName: "knowledge-doc-f1"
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
                objectName: "knowledge-doc-f3"
                visible: docDialog.kind !== "snippet"
                QQC.ContextMenu.menu: TextEditMenu { editor: f3 }
                Layout.fillWidth: true
                placeholderText: I18n.t(docDialog.kind === "ref" ? "docs.field.url" : "docs.field.mmHandle")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                background: FieldFrame {}
                onAccepted: docDialog.commit()
            }
            QQC.ScrollView {
                visible: docDialog.kind === "snippet"
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.px(200)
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
                    wrapMode: TextEdit.NoWrap
                    background: FieldFrame {}
                    CodeHighlighter {
                        target: docDialog.kind === "snippet" ? codeArea.textDocument : null // qmllint disable missing-type
                        language: f2.text.trim()
                        palette: Theme.codePalette
                    }
                    // Enter is a new line in code; Ctrl+Enter saves.
                    Keys.onPressed: (e) => {
                        if (DesktopKeys.atEdge(codeArea, e)) return;
                        if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) {
                            docDialog.commit();
                            e.accepted = true;
                        }
                    }
                }
            }
        }
        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: docDialog.cancelDraft() }
            PillButton {
                objectName: "knowledge-doc-save"
                text: I18n.t("editor.btn.save")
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
    QQC.Dialog {
        PopupArrival { popup: renamePopup }
        id: renamePopup
        objectName: "note-rename"
        property string noteId: ""
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        anchors.centerIn: QQC.Overlay.overlay
        parent: QQC.Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(380, QQC.Overlay.overlay)
        // The menu item's "…" is not the dialog's (A4-11).
        title: I18n.t("notes.rename.title")

        // Why Save did nothing: an empty name, a name taken (IDIOT-KNOW-3/13).
        property string error: ""
        // The same name in another folder is allowed, but [[name]] then has
        // two notes to open: said while it is typed, not found out later
        // (A4-10). Which one a link opens: its own folder's, else the first.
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
            renamePopup.open();
            titleField.forceActiveFocus();
            titleField.selectAll();
        }

        // The dialog stays open with a word why instead of closing on a
        // name that was not taken.
        function commit() {
            const title = titleField.text.trim();
            if (title.length === 0) {
                renamePopup.error = I18n.t("notes.rename.err.empty");
            } else if (AppController.noteTitleTaken(title, folderField.text.trim(), renamePopup.noteId)) {
                renamePopup.error = I18n.t("notes.rename.err.taken").arg(title);
            } else {
                AppController.renameNote(renamePopup.noteId, title);
                AppController.moveNoteToFolder(renamePopup.noteId, folderField.text);
                renamePopup.close();
                return;
            }
            titleField.forceActiveFocus();
            titleField.selectAll();
        }

        background: ModalSurface {}

        contentItem: ColumnLayout {
            spacing: Theme.spMd
            FieldLabel { text: I18n.t("notes.rename.name") }
            QQC.TextField {
                id: titleField
                QQC.ContextMenu.menu: TextEditMenu { editor: titleField }
                Accessible.name: I18n.t("notes.rename.name")
                objectName: "note-rename-title"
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
                text: I18n.t("notes.rename.warn.elsewhere").arg(titleField.text.trim()).arg(renamePopup.elsewhere)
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
            // Folder autocomplete suggestions when moving a note.
            Flow {
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                spacing: Theme.spXs
                visible: folderSuggestions.model.length > 0
                Repeater {
                    id: folderSuggestions
                    model: {
                        const q = folderField.text.trim().toLowerCase();
                        return (root.folderList || []).filter(f => f.toLowerCase().indexOf(q) >= 0 && f !== folderField.text.trim()).slice(0, 8);
                    }
                    delegate: PillButton {
                        required property string modelData
                        small: true
                        text: modelData
                        onClicked: folderField.text = modelData
                    }
                }
            }
        }

        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: renamePopup.close() }
            PillButton { text: I18n.t("editor.btn.save"); primary: true; solid: Style.fills; onClicked: renamePopup.commit() }
        }
    }

    // ── New Folder dialog ──────────────────────────────────────────
    QQC.Dialog {
        id: newFolderPopup
        objectName: "note-folder-new"
        PopupArrival { popup: newFolderPopup }
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        parent: QQC.Overlay.overlay
        anchors.centerIn: parent
        padding: Theme.sp2xl
        title: I18n.t("notes.folder.new")
        function openNew(prefix) {
            newFolderInput.text = prefix ? String(prefix) + "/" : "";
            newFolderPopup.open();
            newFolderInput.forceActiveFocus();
            newFolderInput.cursorPosition = newFolderInput.length;
        }
        function commit() {
            const p = newFolderInput.text.trim();
            if (p.length > 0) root.addFolder(p);
            newFolderPopup.close();
        }
        background: ModalSurface {}
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            FieldLabel { text: I18n.t("notes.rename.folder") }
            QQC.TextField {
                id: newFolderInput
                objectName: "note-folder-new-input"
                Layout.fillWidth: true
                Layout.preferredWidth: 320
                placeholderText: I18n.t("notes.folderPlaceholder")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontMono
                background: FieldFrame {}
                onAccepted: newFolderPopup.commit()
            }
        }
        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: newFolderPopup.close() }
            PillButton { text: I18n.t("common.create"); primary: true; onClicked: newFolderPopup.commit() }
        }
    }

    // ── Explicit Merge Notes dialog with confirmation ─────────────
    QQC.Dialog {
        id: mergeDialog
        objectName: "note-merge-dialog"
        PopupArrival { popup: mergeDialog }
        property string sourceId: ""
        property string sourceTitle: ""
        property string targetId: ""
        modal: true
        QQC.Overlay.modal: ModalScrim {}
        parent: QQC.Overlay.overlay
        anchors.centerIn: parent
        padding: Theme.sp2xl
        title: I18n.t("notes.merge.title")
        function openFor(id, title) {
            mergeDialog.sourceId = id;
            mergeDialog.sourceTitle = title;
            mergeDialog.targetId = "";
            mergeDialog.open();
        }
        background: ModalSurface {}
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                Layout.preferredWidth: 360
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: I18n.t("notes.merge.body").arg(mergeDialog.sourceTitle)
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
            }
            AppComboBox {
                id: mergeTargetCombo
                Layout.fillWidth: true
                textRole: "title"
                valueRole: "id"
                model: {
                    const out = [];
                    const m = AppController.notes;
                    const rId = m.roleOf("id"), rTitle = m.roleOf("title");
                    for (let i = 0; i < m.rowCount(); i++) {
                        const idx = m.index(i, 0);
                        const nid = String(m.data(idx, rId) || "");
                        if (nid === mergeDialog.sourceId) continue;
                        out.push({ id: nid, title: String(m.data(idx, rTitle) || nid) });
                    }
                    return out;
                }
            }
        }
        footer: RowLayout {
            spacing: Theme.spMd
            Layout.margins: Theme.sp2xl
            Item { Layout.fillWidth: true }
            PillButton { text: I18n.t("common.cancel"); onClicked: mergeDialog.close() }
            PillButton {
                objectName: "note-merge-confirm"
                text: I18n.t("notes.merge.confirm")
                danger: true
                enabled: mergeTargetCombo.currentIndex >= 0
                onClicked: {
                    const dst = String(mergeTargetCombo.currentValue || "");
                    if (dst.length > 0 && mergeDialog.sourceId.length > 0)
                        AppController.mergeNotes(mergeDialog.sourceId, dst);
                    mergeDialog.close();
                }
            }
        }
    }
}
