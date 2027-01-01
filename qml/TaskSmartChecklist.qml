pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp
import "TaskFormDraft.js" as Form

// A Jira ticket's Smart Checklist (dogfood 2026-10-22 #6): the items under
// the tracker's text, each with its status as a soft chip before it (owner
// pick «Мягкие чипы», dogfood 2026-10-23, ChecklistStatusMark): a finished
// or cancelled one's text struck through. Read only unless `editable` (owner item 16, writing to the
// tracker switched on): then the status is a button for the project's
// statuses (Pick-Edit), s on a row opens it, digits 1–9 pick; an item's
// text is edited in place (double click, Enter or F2 on the row); "+ пункт
// a" adds one at the end. What is picked goes out as a signal; the card's
// list changes when the controller says so, never here.
// A header line is a group label. Its height is its content: a long list
// shows its first open items and "ещё N" (Main / Heavy sheets), so it never
// takes half the screen.
//
// Each item may carry `statusName` and `category` (the project's own Smart
// Checklist statuses); without them the label and the kind come from the
// item's state.
ColumnLayout {
    id: root
    objectName: "task-doc-smart-checklist"

    // [{text, state: todo|done|progress|skipped|header, details?, level?,
    //   statusName?, category?}]
    property var items: []
    property string taskId: ""
    // The head line ("Чек-лист · Smart Checklist  2 из 4"); off when a
    // block header above says it.
    property bool showHead: true
    // How many open items a long list shows folded.
    property int foldAt: 8
    // Writing to the tracker is on for this ticket.
    property bool editable: false
    // The project's statuses for the picker: [{name, category, builtin}].
    property var statuses: []
    // `index` is the item's index in `items` (headers count), as the
    // controller's setTrackerChecklistItem* take it.
    signal statusPicked(int index, string name)
    signal textEdited(int index, string text)
    signal itemAdded(string text)
    signal editInvalidated()
    signal revealRequested(Item field)

    // The index (in `items`) of the item whose text is being edited, -1.
    property int editingIndex: -1
    property bool adding: false
    // The item the keyboard is on, kept across a new list (an edit coming
    // back from the controller rebuilds the rows).
    property int _focusIndex: -1
    readonly property var statusMenu: statusOptions.instance
    // Jira addresses a checklist item by index. Only the list that was
    // visible when editing started can give that index its meaning.
    property string _origin: ""
    property var _form: null
    property var _candidate: null
    property var _sent: new Map()
    property var _index: null
    property var _parts: []
    readonly property bool hasDrafts: root.editable && root._parts.length > 0
    // Keep an index of opaque keys. If the original row disappears,
    // recover the draft as a new item, never as a replacement by index.
    function loadDrafts() {
        root._index = root.editable ? Form.context(AppController, root.taskId, "smart-index") : null;
        root._parts = root._index ? root.partsFor(root._index) : [];
    }
    function partsFor(index) {
        return Form.read(AppController, index).split(",").filter(part => /^(?:add|[0-9a-f]{32})$/.test(part));
    }
    function remember(index, part, keep) {
        if (!index) return;
        const here = root._index && index.key === root._index.key;
        const list = here ? root._parts : root.partsFor(index);
        if (list.includes(part) === keep) return;
        const next = keep ? list.concat([part]) : list.filter(id => id !== part);
        Form.store(AppController, index, next.join(","));
        if (here) root._parts = next;
    }
    property string _typed: ""
    property string _original: ""
    function stash() {
        stashTimer.stop();
        if (!root._form) return;
        const value = root._typed === root._original ? "" : root._typed;
        if (Form.store(AppController, root._form, value))
            root.remember(root._index, root._form.part, !!value.trim());
    }
    // Keep an edit on the same line across a reorder, never on a new
    // line at its old index. Duplicate lines have no stable identity, so
    // keep their position only inside the exact list the user saw.
    readonly property var _lineKeys: {
        if (!root.editable || !root.taskId) return [];
        const counts = new Map();
        const hashes = root.items.map(item => {
            if (!item || item.state === "header") return "";
            const hash = Qt.md5(JSON.stringify([item.text, item.level, item.details]));
            counts.set(hash, (counts.get(hash) || 0) + 1);
            return hash;
        });
        let revision = "";
        return hashes.map((hash, i) => {
            if (!hash || counts.get(hash) === 1) return hash;
            if (!revision) revision = Qt.md5(JSON.stringify(root.items));
            return Qt.md5(JSON.stringify([hash, revision, i]));
        });
    }
    readonly property var detached: {
        if (!root.hasDrafts || root._form) return [];
        const live = new Set(root._lineKeys);
        return root._parts.filter(id => id !== "add" && !live.has(id)).map(id => {
            const form = Form.context(AppController, root.taskId, "smart", id);
            return {form: form, text: Form.read(AppController, form)};
        }).filter(row => !!row.text);
    }
    function begin(index, part) {
        root.park(false);
        if (!Form.current(AppController, root._index)) root.loadDrafts();
        root._origin = root.revision();
        root._form = Form.context(AppController, root.taskId, "smart", part || (index < 0 ? "add" : root._lineKeys[index]));
        root._original = index < 0 ? "" : String(root.items[index].text || "");
        root._typed = Form.read(AppController, root._form) || root._original;
    }
    function park(submitting) {
        root.stash();
        if (submitting) root._candidate = { form: root._form, text: root._typed, index: root.editingIndex, registry: root._index };
        root._form = null;
        root.editingIndex = -1;
        root.adding = false;
        root._typed = "";
        root._original = "";
        addField.text = "";
    }
    function markSent(plan) {
        const draft = root._candidate;
        if (plan.action !== "overwrite") root._sent.delete(plan.taskId);
        if (draft && draft.form && draft.form.task === plan.taskId && draft.index === plan.index
            && draft.text.trim() === plan.value && ["text", "add"].includes(plan.action))
            root._sent.set(plan.taskId, draft);
        root._candidate = null;
    }
    function settle(task, outcome) {
        const sent = root._sent.get(task);
        if (!sent || outcome === "conflict") return;
        root._sent.delete(task);
        if ((outcome !== "ok" && outcome !== "unchanged") || !Form.current(AppController, sent.form)) return;
        if (root._form && sent.form.key === root._form.key) {
            root.stash();
            if (sent.text === root._typed) root._original = root._typed;
        }
        if (Form.clear(AppController, sent.form, sent.text))
            root.remember(sent.registry, sent.form.part, false);
    }
    function handleBack() {
        if (statusOptions.visible) { statusOptions.close(); return true; }
        if (root.editingIndex < 0 && !root.adding) return false;
        const index = root.editingIndex;
        root.park(false);
        if (index >= 0) root.focusItem(index);
        else addCA.forceActiveFocus(Qt.OtherFocusReason);
        return true;
    }
    Timer { id: stashTimer; interval: 450; onTriggered: root.stash() }
    Component.onDestruction: root.stash()
    Connections { target: Qt.application; function onAboutToQuit() { root.stash(); } }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.resetEditor(); root._sent.clear(); root._index = null; root._parts = []; }
    }
    onTaskIdChanged: { root.resetEditor(); root.loadDrafts(); }
    onEditableChanged: {
        if (!root.editable) root.resetEditor();
        root.loadDrafts();
    }
    function revision(): string {
        return JSON.stringify([root.taskId, AppController.trackerEditPreview(root.taskId, "checklist").key, root.items]);
    }
    function resetEditor() {
        root.park(false);
        root._candidate = null;
        root._origin = "";
        root._focusIndex = -1;
        if (root.statusMenu) root.statusMenu.itemIndex = -1;
        statusOptions.close();
        root.expanded = false;
    }
    function currentEdit(): bool {
        if (root.editable && root._origin === root.revision()) return true;
        root.resetEditor();
        root.editInvalidated();
        return false;
    }
    onItemsChanged: {
        if (!root._long) root.expanded = false;
        if (root._origin && (root.editingIndex >= 0 || root.adding || statusOptions.visible))
            root.currentEdit();
    }

    function openStatusMenu(index: int, anchor: Item) {
        if (!root.editable || !root.items[index] || root.statuses.length === 0) return;
        root.park(false);
        root._origin = root.revision();
        const menu = statusOptions.obtain();
        menu.itemIndex = index;
        menu.current = root.labelOf(root.items[index]);
        menu.popup(anchor, 0, anchor.height + Theme.spXs);
        // On the item's own status, so the keys (digits, arrows) are the
        // menu's at once.
        const at = root.statuses.findIndex(s => String(s.name || "") === menu.current);
        menu.currentIndex = Math.max(0, at);
    }
    function startEdit(index) {
        if (!root.editable || !root.items[index] || root.items[index].state === "header") return;
        root.begin(index);
        root.editingIndex = index;
    }
    function startAdd(part) {
        if (!root.editable) return;
        root.begin(-1, part);
        addField.text = root._typed;
        addField.cursorPosition = addField.length;
        root.expanded = true;
        // "+ пункт" hides under the field: the keyboard off it first.
        if (addCA.activeFocus) addLine.forceActiveFocus();
        root.adding = true;
    }
    function focusItem(index) {
        root._focusIndex = index;
        for (let i = 0; i < rows.count; i++) {
            const r = rows.itemAt(i) as ChecklistRow;
            if (r && r.srcIndex === index) { r.forceActiveFocus(); return true; }
        }
        return false;
    }
    function revealFirstUnfinished() {
        const index = root.items.findIndex(item => item && item.state !== "header"
            && String(item.text || "").length > 0 && !["done", "cancelled"].includes(root.categoryOf(item)));
        return index >= 0 && root.focusItem(index);
    }

    // "done" | "progress" | "blocked" | "cancelled" | "todo"
    function categoryOf(it) {
        const c = String((it && it.category) ?? "").toLowerCase();
        if (c.length > 0) {
            if (c === "done" || c === "closed" || c === "complete" || c === "completed") return "done";
            if (c === "in-progress" || c === "progress" || c === "inprogress" || c === "in_progress" || c === "indeterminate" || c === "review")
                return "progress";
            if (c === "blocked" || c === "problem" || c === "error") return "blocked";
            if (c === "cancelled" || c === "canceled" || c === "skipped" || c === "cancel") return "cancelled";
            return "todo";
        }
        const s = String((it && it.state) || "todo");
        return s === "done" ? "done" : s === "progress" ? "progress" : s === "skipped" ? "cancelled" : "todo";
    }
    function labelOf(it) {
        const n = String((it && it.statusName) ?? "");
        if (n.length > 0) return n;
        const s = String((it && it.state) || "todo");
        return I18n.t("taskdoc.smart.st." + (s === "done" || s === "progress" || s === "skipped" ? s : "todo"));
    }

    readonly property var _counted: root.items.filter(i => i && i.state !== "header" && String(i.text || "").length > 0)
    readonly property int doneCount: root._counted.filter(i => root.categoryOf(i) === "done").length
    readonly property int progressCount: root._counted.filter(i => root.categoryOf(i) === "progress").length
    readonly property int closedCount: root._counted.filter(i => { const c = root.categoryOf(i); return c === "done" || c === "cancelled"; }).length
    readonly property int totalCount: root._counted.length
    readonly property int leftCount: root.totalCount - root.closedCount

    // Folded: a list longer than foldAt shows its first open items, the
    // closed ones hidden; "ещё N" shows the rest.
    property bool expanded: false
    readonly property bool _long: root.totalCount > root.foldAt
    // The rows drawn, as indices into `items`.
    readonly property var _shownIdx: {
        const all = [];
        for (let i = 0; i < root.items.length; i++) all.push(i);
        if (!root._long || root.expanded) return all;
        const out = [];
        const counted = [];
        for (let i = 0; i < root.items.length && out.length < root.foldAt; i++) {
            const it = root.items[i];
            if (!it || it.state === "header" || String(it.text || "").length === 0) continue;
            if (counted.length < root.foldAt) counted.push(i);
            const c = root.categoryOf(it);
            if (c === "done" || c === "cancelled") continue;
            out.push(i);
        }
        // Everything closed: the first ones, as they are.
        if (out.length === 0) return counted;
        return out;
    }
    readonly property var _shown: root._shownIdx.map(i => root.items[i])
    readonly property int hiddenCount: root._long && !root.expanded
                                       ? root.totalCount - root._shown.filter(i => i && i.state !== "header").length : 0
    readonly property bool closedHidden: root._long && !root.expanded && root.closedCount > 0

    visible: root.totalCount > 0 || root.hasDrafts
    spacing: 0

    RowLayout {
        visible: root.showHead
        Layout.fillWidth: true
        Layout.bottomMargin: Theme.spXs
        spacing: Theme.spSm
        Text {
            objectName: "smart-cl-heading"
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.smart.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwHeading
        }
        Text {
            objectName: "smart-cl-count"
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.smart.count").arg(root.doneCount).arg(root.totalCount)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Item { Layout.fillWidth: true }
    }

    // Keep the text aligned without wasting a wide column on short states.
    // A long project-specific state can use the space on larger windows.
    FontMetrics { id: labelMetrics; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
    readonly property real _chipColumn: {
        let widest = Theme.px(76);
        for (const item of root._shown.slice(0, 60)) {
            if (!item || item.state === "header") continue;
            widest = Math.max(widest, labelMetrics.advanceWidth(root.labelOf(item)) + 2 * Theme.spMd
                              + (root.editable ? Theme.px(18) : 0));
        }
        return Math.ceil(Math.min(widest, Theme.px(250), Math.max(Theme.px(76), root.width * 0.32)));
    }

    Repeater {
        id: rows
        model: root._shownIdx.length
        delegate: ChecklistRow {}
    }

    // One item: the chip (a button when editable), the text, its details.
    // Enter and the visible button both open the existing write preview.
    // Leaving the editor parks a draft without requesting a server update.
    component EditControls: Flow {
        id: actions
        required property bool changed
        required property string prefix
        signal finish(bool review)
        spacing: Theme.spXs
        PillButton {
            objectName: actions.prefix + "-review"
            text: I18n.t("taskdoc.edit.review")
            primary: true
            small: true
            enabled: actions.changed
            onClicked: actions.finish(true)
        }
        PillButton {
            objectName: actions.prefix + "-park"
            text: I18n.t("editor.desc.collapse")
            actionHint: I18n.t("ticket.smart.park")
            small: true
            onClicked: actions.finish(false)
        }
        Keys.onEscapePressed: e => { if (!e.isAutoRepeat) actions.finish(false); }
    }

    component ChecklistRow: Item {
        id: row
        required property int index
        readonly property int srcIndex: root._shownIdx[row.index] ?? -1
        readonly property var item: root.items[row.srcIndex] || ({})
        readonly property string state_: String(row.item.state || "todo")
        readonly property bool header: row.state_ === "header"
        readonly property string cat: root.categoryOf(row.item)
        readonly property bool finished: row.cat === "done" || row.cat === "cancelled"
        readonly property bool editing: row.srcIndex >= 0 && root.editingIndex === row.srcIndex
        objectName: "smart-cl-item-" + row.index
        Layout.fillWidth: true
        Layout.topMargin: row.header && row.index > 0 ? Theme.spSm : 0
        implicitHeight: rowCol.implicitHeight
        activeFocusOnTab: root.editable && !row.header
        Accessible.role: row.header ? Accessible.Heading : Accessible.ListItem
        Accessible.name: root.labelOf(row.item) + " · " + String(row.item.text || "")
        Component.onCompleted: if (root.editable && root._focusIndex === row.srcIndex && !row.header)
                                   Qt.callLater(() => { if (row && root._focusIndex === row.srcIndex) row.forceActiveFocus(); })
        onActiveFocusChanged: if (activeFocus) {
            root._focusIndex = row.srcIndex;
            root.revealRequested(row);
        }

        function step(dy) {
            for (let i = row.index + dy; i >= 0 && i < rows.count; i += dy) {
                const r = rows.itemAt(i) as ChecklistRow;
                if (r && !r.header) { r.forceActiveFocus(); return; }
            }
            if (dy > 0 && addLine.visible) addCA.forceActiveFocus();
        }
        // The keymap's keys that mean something here (Main asks first): s
        // opens the status, j / k walk the items.
        readonly property var claimedKeys: root.editable ? ["task.schedule", "task.rename", "board.cursorDown", "board.cursorUp"]
                                                        : ["board.cursorDown", "board.cursorUp"]
        function runClaimed(id) {
            if (row.editing || row.header) return false;
            if (root.editable && id === "task.rename") { root.startEdit(row.srcIndex); return true; }
            if (root.editable && id === "task.schedule") { root.openStatusMenu(row.srcIndex, chip); return true; }
            if (id === "board.cursorDown") { row.step(1); return true; }
            if (id === "board.cursorUp") { row.step(-1); return true; }
            return false;
        }
        Keys.onPressed: (e) => {
            if (row.editing || row.header) return;
            if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
            if (e.key === Qt.Key_Down) row.step(1);
            else if (e.key === Qt.Key_Up) row.step(-1);
            else if (!root.editable) return;
            else if (e.key === Qt.Key_S) root.openStatusMenu(row.srcIndex, chip);
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_F2) root.startEdit(row.srcIndex);
            else if (e.key === Qt.Key_A) root.startAdd();
            else return;
            e.accepted = true;
        }

        Rectangle {
            visible: row.activeFocus
            anchors.fill: parent
            anchors.leftMargin: -Theme.spXs
            anchors.rightMargin: -Theme.spXs
            radius: Theme.radiusSm
            color: Theme.rowHighlight
        }

        ColumnLayout {
            id: rowCol
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 0

            // A group label.
            Text {
                visible: row.header
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                text: String(row.item.text || "")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwHeading
            }
            RowLayout {
                visible: !row.header
                Layout.fillWidth: true
                // The sheet's row: 6 above and under, 10 between the status
                // and the text.
                Layout.topMargin: Theme.spSm
                Layout.bottomMargin: Theme.spSm
                spacing: Theme.spLg
                // The status: a soft chip in a column of its own (110),
                // the button for the project's statuses while writes are on.
                Item {
                    id: chip
                    objectName: "smart-cl-chip-" + row.index
                    readonly property string category: row.cat
                    Layout.preferredWidth: root._chipColumn
                    Layout.preferredHeight: mark.implicitHeight
                    Layout.alignment: Qt.AlignTop
                    ChecklistStatusMark {
                        id: mark
                        labelName: "smart-cl-state-" + row.index
                        width: Math.min(implicitWidth, chip.width)
                        statusName: root.labelOf(row.item)
                        category: row.cat
                        caret: root.editable && (chipCA.hovered || chipCA.keyboardFocused || row.activeFocus)
                        border.width: chipCA.keyboardFocused ? 1 : 0
                        border.color: Theme.focusRing
                        HoverHandler { id: statusHover; enabled: !root.editable }
                        QQC.ToolTip.visible: statusHover.hovered && mark.implicitWidth > mark.width
                        QQC.ToolTip.delay: 450
                        QQC.ToolTip.text: mark.words
                    }
                    ClickArea {
                        id: chipCA
                        objectName: "smart-cl-chip-button-" + row.index
                        enabled: root.editable
                        // The row is the Tab stop; s or a click opens it.
                        activeFocusOnTab: false
                        label: I18n.t("taskdoc.edit.statusOf").arg(String(row.item.text || ""))
                        tip: (mark.implicitWidth > mark.width ? mark.words + "\n" : "") + I18n.t("taskdoc.edit.statusTip")
                        onActivated: root.openStatusMenu(row.srcIndex, chip)
                    }
                    Accessible.role: Accessible.StaticText
                    Accessible.name: root.labelOf(row.item)
                }
                Text {
                    id: itemText
                    objectName: "smart-cl-text-" + row.index
                    visible: !row.editing
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: String(row.item.text || "")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: row.finished ? Theme.textDim : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.strikeout: row.finished
                    HoverHandler {
                        id: editHover
                        enabled: root.editable
                        cursorShape: Qt.IBeamCursor
                    }
                    QQC.ToolTip.visible: editHover.hovered && root.editable
                    QQC.ToolTip.delay: 650
                    QQC.ToolTip.text: I18n.t("ticket.smart.editHint")
                    TapHandler {
                        enabled: root.editable
                        onDoubleTapped: root.startEdit(row.srcIndex)
                    }
                }
                DesktopField {
                    id: itemField
                    Accessible.name: I18n.t("ticket.smart.editItem")
                    Layout.minimumWidth: 0
                    objectName: "smart-cl-edit-" + row.index
                    visible: row.editing
                    Layout.fillWidth: true
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    color: Theme.text
                    selectByMouse: true
                    background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.color: Theme.focusRing; border.width: 1 }
                    property bool _done: false
                    function finish(commit) {
                        if (itemField._done || !row.editing || itemField.inputMethodComposing || (commit && !root.currentEdit())) return;
                        itemField._done = true;
                        const text = itemField.text.trim();
                        const send = commit && text.length > 0 && text !== String(row.item.text || "");
                        root.park(send);
                        row.forceActiveFocus();
                        if (send) root.textEdited(row.srcIndex, text);
                    }
                    onTextChanged: if (row.editing && root._form) {
                        root._typed = itemField.text;
                        if (!itemField.inputMethodComposing) stashTimer.restart();
                    }
                    onActiveFocusChanged: if (!activeFocus && row.editing) root.stash()
                    // Enter requests confirmation. Moving focus to another
                    // control or another ticket must never request a write.
                    Keys.onReturnPressed: (e) => { itemField.finish(true); e.accepted = true; }
                    Keys.onEnterPressed: (e) => { itemField.finish(true); e.accepted = true; }
                    // Esc leaves the draft here; the next Esc
                    // is the document's again.
                    Keys.onEscapePressed: (e) => { itemField.finish(false); e.accepted = true; }
                }
            }
            Loader {
                active: row.editing
                visible: active
                Layout.fillWidth: true
                Layout.leftMargin: row.width > Theme.px(500) ? root._chipColumn + Theme.spLg : 0
                Layout.bottomMargin: Theme.spMd
                sourceComponent: EditControls {
                    prefix: "smart-cl-edit-" + row.index
                    changed: !!itemField.text.trim() && itemField.text.trim() !== String(row.item.text || "")
                    onFinish: review => itemField.finish(review)
                }
            }
            // "> details" lines under an item ("Ждём схему от Finance").
            Text {
                visible: !row.header && String(row.item.details || "").length > 0
                Layout.fillWidth: true
                Layout.leftMargin: root._chipColumn + Theme.spLg
                Layout.topMargin: -Theme.spXs
                Layout.bottomMargin: Theme.spSm
                lineHeight: 1.15
                text: String(row.item.details || "")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        onEditingChanged: if (row.editing) {
            itemField._done = false;
            itemField.text = root._typed;
            itemField.forceActiveFocus();
            root.revealRequested(itemField);
            if (root._typed === root._original) itemField.selectAll();
            else itemField.cursorPosition = itemField.length;
        }
    }

    // "ещё 12 · готовые скрыты" / "Свернуть".
    Text {
        id: moreText
        objectName: "smart-cl-more"
        visible: root._long
        Layout.topMargin: Theme.spSm
        Layout.bottomMargin: Theme.spXs
        textFormat: Text.PlainText
        text: root.expanded ? I18n.t("taskdoc.smart.less")
              : I18n.t("taskdoc.smart.more").arg(root.hiddenCount)
                + (root.closedHidden ? " · " + I18n.t("taskdoc.smart.closedHidden") : "")
        color: moreCA.hovered || moreCA.keyboardFocused ? Theme.text : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.underline: moreCA.hovered
        ClickArea {
            id: moreCA
            objectName: "smart-cl-more-toggle"
            label: moreText.text
            showTip: false
            checkable: true
            checked: root.expanded
            onActivated: { root.park(false); root.expanded = !root.expanded; }
        }
    }

    Repeater {
        model: root.detached
        delegate: ColumnLayout {
            id: recovered
            required property var modelData
            objectName: "smart-cl-recovered"
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            spacing: Theme.spXs
            Text {
                Layout.fillWidth: true
                text: I18n.t("ticket.smart.recovered")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            Text {
                Layout.fillWidth: true
                text: recovered.modelData.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            Flow {
                Layout.fillWidth: true
                spacing: Theme.spXs
                PillButton {
                    objectName: "smart-cl-as-new"
                    small: true
                    text: I18n.t("ticket.smart.asNew")
                    onClicked: {
                        const form = recovered.modelData.form;
                        if (Form.current(AppController, form) && form.task === root.taskId) root.startAdd(form.part);
                    }
                }
                PillButton {
                    objectName: "smart-cl-drop"
                    small: true
                    text: I18n.t("ticket.draft.clear")
                    onClicked: {
                        const draft = recovered.modelData;
                        if (Form.current(AppController, draft.form) && draft.form.task === root.taskId
                            && Form.clear(AppController, draft.form, draft.text))
                            root.remember(root._index, draft.form.part, false);
                    }
                }
            }
        }
    }
    // "+ пункт a": a new item at the end of the list.
    Item {
        id: addLine
        objectName: "smart-cl-add"
        visible: root.editable
        Layout.fillWidth: true
        Layout.topMargin: Theme.spSm
        Layout.bottomMargin: Theme.spXs
        implicitHeight: root.adding ? addField.implicitHeight : addText.implicitHeight
        Text {
            id: addText
            visible: !root.adding
            text: I18n.t(root._parts.includes("add") ? "ticket.draft.resume" : "taskdoc.edit.addItem")
                  + (Style.keyHints ? "  <font face=\"" + Theme.fontMono + "\">a</font>" : "")
            textFormat: Text.StyledText
            color: addCA.hovered || addCA.keyboardFocused ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            ClickArea {
                id: addCA
                objectName: "smart-cl-add-button"
                label: I18n.t(root._parts.includes("add") ? "ticket.draft.resume" : "taskdoc.edit.addItem")
                showTip: false
                onActivated: root.startAdd()
            }
        }
        DesktopField {
            id: addField
            Accessible.name: I18n.t("taskdoc.edit.addItemPh")
            objectName: "smart-cl-add-field"
            visible: root.adding
            width: parent.width
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderText: I18n.t("taskdoc.edit.addItemPh")
            placeholderTextColor: Theme.textDim
            background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.color: Theme.focusRing; border.width: 1 }
            function finish(commit) {
                if (!root.adding || addField.inputMethodComposing || (commit && !root.currentEdit())) return;
                const text = addField.text.trim();
                root.park(commit && text.length > 0);
                addCA.forceActiveFocus();
                if (commit && text.length > 0) root.itemAdded(text);
            }
            onTextChanged: if (root.adding && root._form) {
                root._typed = addField.text;
                if (!addField.inputMethodComposing) stashTimer.restart();
            }
            onActiveFocusChanged: if (!activeFocus && root.adding) root.stash()
            Keys.onReturnPressed: (e) => { addField.finish(true); e.accepted = true; }
            Keys.onEnterPressed: (e) => { addField.finish(true); e.accepted = true; }
            // Esc leaves the new item unsent; the next Esc is the document's.
            Keys.onEscapePressed: (e) => { addField.finish(false); e.accepted = true; }
        }
    }
    EditControls {
        visible: root.adding && root.editable
        Layout.fillWidth: true
        prefix: "smart-cl-add"
        changed: !!addField.text.trim()
        onFinish: review => addField.finish(review)
    }
    onAddingChanged: if (root.adding) Qt.callLater(() => {
        if (root && root.adding) { addField.forceActiveFocus(); root.revealRequested(addField); }
    })

    // The project's statuses (Pick-Edit): their names, digits 1–9 pick.
    PopupSlot {
        id: statusOptions
        host: root
        factory: AppMenu {
            id: statusMenu
            objectName: "smart-cl-status-menu"
            property int itemIndex: -1
            property string current: ""
            Instantiator {
                model: root.statuses
                delegate: AppMenuItem {
                    id: stItem
                    required property var modelData
                    required property int index
                    objectName: "smart-cl-status-" + stItem.index
                    text: String(stItem.modelData.name || "")
                    number: stItem.index < 9 ? stItem.index + 1 : 0
                    marked: stItem.text === statusMenu.current
                    onTriggered: if (statusMenu.itemIndex >= 0 && root.currentEdit())
                                     root.statusPicked(statusMenu.itemIndex, stItem.text)
                }
                onObjectAdded: (i, o) => statusMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => statusMenu.removeItem(o)
            }
            // The keyboard back on the row it came from.
            onClosed: if (statusMenu.itemIndex >= 0) {
                const at = statusMenu.itemIndex;
                const origin = root._origin;
                Qt.callLater(() => { if (root && origin === root._origin && origin === root.revision()) root.focusItem(at); });
            }
        }
    }
}
