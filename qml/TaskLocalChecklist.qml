pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The card's own checklist (APP-236): my steps, at any depth, never sent to
// the tracker and never rewritten by a pull. One row per item; the keyboard
// works the list: Space / x / d tick, j k or ↑/↓ walk, Enter or F2 edit,
// Alt+→ / Alt+← a level deeper / shallower (Tab in the edit field too; on a
// row Tab moves on, A1-11), Alt+↑/↓ move with the sub-items, Delete remove,
// u undo, C make it a card of its own. A tick on a parent ticks everything under it; a
// parent all of whose children are done closes itself, drawn with its own
// mark. "As text" edits the whole list as lines ("-- [x] item").
ColumnLayout {
    id: root
    objectName: "task-doc-checklist"

    property string taskId: ""
    // Bumped by the document on every change to the tasks.
    property int rev: 0
    signal openTask(string id)
    // Tab / Shift+Tab in the add field: the document moves the keyboard on.
    signal tabOut(bool forward)

    // A QVariantList model rebuilds every delegate when reassigned. Keep
    // the editing row mounted across timer ticks and incoming tracker data.
    property var items: []
    property var _rowOrigin: ({})
    property bool _finishing: false
    function reloadItems() {
        if (root._editId || root._finishing) return;
        root.items = root.taskId ? AppController.taskChecklist(root.taskId) : [];
    }
    onRevChanged: root.reloadItems()
    function startEdit(id: string) {
        if (!root._here || root._editId) return;
        const row = root.items.find(item => item.id === id);
        if (!row) return;
        root._rowOrigin = Object.assign({}, root.planInput,
            { itemId: id, itemText: row.text, cardId: row.cardId || "" });
        root._editId = id;
    }
    function finishEdit(text: string, commit: bool): bool {
        if (root._finishing || !root._editId) return false;
        root._finishing = true;
        const original = root._rowOrigin;
        root._editId = "";
        root._rowOrigin = ({});
        const ok = !commit || AppController.saveTaskInput(root.taskId, original, text);
        root._finishing = false;
        root.reloadItems();
        return ok;
    }
    readonly property int doneCount: root.items.filter(i => i.done).length
    property bool textMode: false
    // The row to give the keyboard back to after the list is rebuilt.
    property string _focusId: ""
    property string _editId: ""
    property string _owner: ""
    property string _profile: ""
    readonly property bool _here: root._owner.length > 0 && root._owner === root.taskId && root._profile === AppController.activeProfileId
    readonly property var planInput: root.rev >= 0 && root.taskId ? AppController.taskInput(root.taskId, "plan") : ({})
    readonly property var stepInput: root.rev >= 0 && root.taskId ? AppController.taskInput(root.taskId, "step") : ({})
    property var _textOrigin: ({})
    property var _stepOrigin: ({})

    function loadStep(origin: var) {
        root._stepOrigin = origin;
        const value = String(origin.value || "");
        if (addField.text !== value) addField.text = value;
    }
    function loadText(origin: var) {
        root._textOrigin = origin;
        const value = String(origin.value || "");
        if (textArea.text !== value) textArea.text = value;
    }
    function startText() {
        if (!root._here) return;
        root.flush();
        root.loadText(AppController.taskInput(root.taskId, "plan"));
        root.textMode = true;
        textArea.forceActiveFocus();
    }
    function saveText() {
        if (!root._here || !root.textMode || textArea.text === root._textOrigin.value) return;
        AppController.saveTaskInput(root.taskId, root._textOrigin, textArea.text);
        root.loadText(AppController.taskInput(root.taskId, "plan"));
    }
    function saveStep() {
        if (!root._here || addField.text === root._stepOrigin.value) return;
        AppController.saveTaskInput(root.taskId, root._stepOrigin, addField.text);
        root.loadStep(AppController.taskInput(root.taskId, "step"));
    }
    function flush() {
        if (!root._here) return;
        root.saveText();
        root.saveStep();
        if (!root._editId) return;
        for (let i = 0; i < rows.count; ++i) {
            const r = rows.itemAt(i) as ItemRow;
            if (r && r.editing) { r.saveEdit(); return; }
        }
    }
    onTaskIdChanged: {
        // The document flushes the departing owner before changing its ID.
        // Disarm focus-loss handlers before hiding any of the old controls.
        root._owner = "";
        root._focusId = "";
        root._editId = "";
        root._rowOrigin = ({});
        root._insertAfter = "";
        root._insertLevel = 1;
        root.adding = false;
        root.textMode = false;
        itemMenu.close();
        itemMenu.item = ({});
        root.loadText({});
        root.loadStep(AppController.taskInput(root.taskId, "step"));
        root._profile = AppController.activeProfileId;
        root._owner = root.taskId;
        root.reloadItems();
    }
    onStepInputChanged: if (root._here && root.stepInput.taskId === root.taskId &&
                             addField.text === root._stepOrigin.value) root.loadStep(root.stepInput)
    onPlanInputChanged: if (root._here && root.textMode && root.planInput.taskId === root.taskId &&
                             textArea.text === root._textOrigin.value) root.loadText(root.planInput)

    spacing: Theme.spXs

    function focusItem(id) {
        root._focusId = id;
        for (let i = 0; i < rows.count; i++) {
            const r = rows.itemAt(i) as ItemRow;
            if (r && r.itemId === id) { r.forceActiveFocus(); return; }
        }
    }
    function focusAdd() { addField.forceActiveFocus(); }

    // Drawn as part of the body (DG-062, H2-Task): a "План" heading in the
    // body's type, the steps as checkbox rows, nothing else at rest. Hidden
    // whole while there are no steps, until "+ свойство → План" asks for it.
    property bool adding: false
    readonly property bool _shown: root.items.length > 0 || root.adding || root.textMode || addField.activeFocus
                                   || !!addField.text || !!root.planInput.conflict || !!root.stepInput.conflict
    visible: root._shown
    function startAdding() {
        root.adding = true;
        const owner = root._owner;
        Qt.callLater(() => { if (root._here && root.adding && root.taskId === owner) root.focusAdd(); });
    }
    HoverHandler { id: listHover }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.spLg
        Layout.bottomMargin: Theme.spXs
        spacing: Theme.spLg
        Text {
            objectName: "cl-heading"
            textFormat: Text.PlainText
            text: I18n.t("local.checklist")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.typeStep(2)
            font.weight: Style.fills ? Theme.fwHeading : Theme.fwTitle
        }
        // Edit the steps as text: offered on hover, not drawn at rest.
        Text {
            objectName: "cl-text-mode"
            visible: root.textMode || listHover.hovered || tmCA.activeFocus
            textFormat: Text.PlainText
            text: root.textMode ? I18n.t("local.checklist.asList") : I18n.t("local.checklist.asText")
            color: tmCA.hovered ? Theme.text : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: tmCA
                label: parent.text
                onActivated: {
                    if (root.textMode) { root.saveText(); root.textMode = false; }
                    else root.startText();
                }
            }
        }
        Item { Layout.fillWidth: true }
    }

    Repeater {
        id: rows
        model: root.textMode ? [] : root.items
        delegate: ItemRow {}
    }

    // A new step — or several: a pasted list is one item per line, levels
    // and ticks read from its dashes and [x]. Enter adds, Shift+Enter is a
    // new line. After Enter on an item being edited, what is typed here goes
    // right after that item, at its level.
    property string _insertAfter: ""
    property int _insertLevel: 1
    QQC.TextArea {
        selectByMouse: true
        id: addField
        Keys.onPressed: (event) => { DesktopKeys.atEdge(addField, event); }
        QQC.ContextMenu.menu: TextEditMenu { editor: addField }
        objectName: "cl-add"
        visible: !root.textMode
        Layout.fillWidth: true
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.PlainText
        // No box (the sheet draws none): the next step's line, which says
        // what it is only when pointed at or typed in.
        placeholderText: addField.activeFocus || listHover.hovered ? I18n.t("local.checklist.addPh") : ""
        placeholderTextColor: Theme.textDim
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsLg
        leftPadding: Theme.iconSize + Theme.spMd + Theme.spXs
        topPadding: Theme.spXs
        bottomPadding: Theme.spXs
        background: Item {}
        function submit() {
            if (!root._here || addField.text.trim().length === 0 || root.stepInput.conflict) return;
            if (root._stepOrigin.value !== root.stepInput.value) { root.saveStep(); return; }
            const id = AppController.addChecklistItems(root.taskId, root._insertAfter, addField.text, root._insertLevel);
            if (!id) return;
            addField.text = "";
            root.saveStep();
            if (root._insertAfter.length > 0) root._insertAfter = id;
        }
        Keys.onReturnPressed: (e) => { if (e.modifiers & Qt.ShiftModifier) { e.accepted = false; return; } addField.submit(); }
        Keys.onEnterPressed: addField.submit()
        Keys.onEscapePressed: { root._insertAfter = ""; addField.text = ""; root.saveStep(); root.adding = false; }
        // Tab moves on, as on a row: it typed a tab into the field for ever,
        // and Done was out of reach by Tab (F2-REG-1).
        Keys.onTabPressed: (e) => { root.tabOut(true); e.accepted = true; }
        Keys.onBacktabPressed: (e) => { root.tabOut(false); e.accepted = true; }
        Keys.onUpPressed: (e) => {
            if (addField.text.length === 0 && root.items.length > 0) root.focusItem(root.items[root.items.length - 1].id);
            else e.accepted = false;
        }
        onActiveFocusChanged: if (!activeFocus) {
            root.saveStep();
            root._insertAfter = "";
            root._insertLevel = 1;
            root.adding = false;
        }
    }

    // ── the list as text ──
    QQC.TextArea {
        id: textArea
        Keys.onPressed: (event) => { DesktopKeys.atEdge(textArea, event); }
        QQC.ContextMenu.menu: TextEditMenu { editor: textArea }
        objectName: "cl-text"
        visible: root.textMode
        Layout.fillWidth: true
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.PlainText
        selectByMouse: true
        color: Theme.text
        font.family: Theme.fontMono
        font.pixelSize: Theme.fsSm
        background: Rectangle {
            radius: Theme.radiusMd
            color: Theme.panel2
            border.width: 1
            border.color: textArea.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
        }
        Keys.onEscapePressed: {
            root.saveText();
            root.textMode = false;
        }
        onActiveFocusChanged: if (!activeFocus) root.saveText()
    }

    AppMenu {
        id: itemMenu
        objectName: "cl-menu"
        property var item: ({})
        AppMenuItem {
            text: I18n.t("local.checklist.edit")
            onTriggered: root.startEdit(itemMenu.item.id)
        }
        AppMenuItem {
            text: itemMenu.item.cardId ? I18n.t("local.checklist.backToList") : I18n.t("local.checklist.toCard")
            onTriggered: {
                if (itemMenu.item.cardId) AppController.checklistCardBack(root.taskId, itemMenu.item.id);
                else AppController.checklistItemToCard(root.taskId, itemMenu.item.id);
            }
        }
        AppMenuSeparator {}
        AppMenuItem {
            text: I18n.t("local.checklist.remove")
            danger: true
            onTriggered: AppController.removeChecklistItem(root.taskId, itemMenu.item.id)
        }
    }

    component ItemRow: FocusScope {
        id: row
        required property var modelData
        required property int index
        readonly property string itemId: row.modelData.id
        readonly property bool editing: root._editId === row.itemId
        objectName: "cl-item-" + row.index
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.chipH, rowLine.implicitHeight + Theme.spXs)
        activeFocusOnTab: true

        Component.onCompleted: if (root._focusId === row.itemId)
                                   Qt.callLater(() => { if (row && root._focusId === row.itemId) row.forceActiveFocus(); })
        onActiveFocusChanged: if (activeFocus) root._focusId = row.itemId

        function act(fn) { root._focusId = row.itemId; fn(); }
        function saveEdit(): bool {
            return root._here && row.editing && root.finishEdit(editField.text, true);
        }

        // The keymap's keys that mean something else on an item (Main asks
        // here first): d ticks this item, not the whole task; j / k walk the
        // items, as the arrows do; u undoes (A4-15: d closed the task, j did
        // nothing, u was dead while Ctrl+Z worked).
        readonly property var claimedKeys: ["task.done", "board.cursorDown", "board.cursorUp", "undo"]
        function runClaimed(id) {
            if (row.editing) return false;
            if (id === "task.done") {
                row.act(() => AppController.toggleChecklistItem(root.taskId, row.itemId));
                return true;
            }
            if (id === "board.cursorDown") { row.step(1); return true; }
            if (id === "board.cursorUp") { row.step(-1); return true; }
            return false;   // undo: the document's own, as Ctrl+Z
        }
        function step(dy) {
            if (dy < 0) {
                if (row.index > 0) root.focusItem(root.items[row.index - 1].id);
            } else if (row.index + 1 < root.items.length) {
                root.focusItem(root.items[row.index + 1].id);
            } else {
                root.focusAdd();
            }
        }

        Keys.onPressed: (e) => {
            if (row.editing) return;
            const alt = (e.modifiers & Qt.AltModifier);
            // x ticks and c makes a card only in the Vim keymap; Space and
            // the item's menu do in both.
            const vim = AppController.keymapScheme === "vim";
            if (e.key === Qt.Key_Space || (vim && e.key === Qt.Key_X && !e.modifiers)) {
                row.act(() => AppController.toggleChecklistItem(root.taskId, row.itemId));
            } else if (alt && e.key === Qt.Key_Right) {
                row.act(() => AppController.indentChecklistItem(root.taskId, row.itemId, 1));
            } else if (alt && e.key === Qt.Key_Left) {
                row.act(() => AppController.indentChecklistItem(root.taskId, row.itemId, -1));
            } else if (alt && e.key === Qt.Key_Up) {
                row.act(() => AppController.moveChecklistItem(root.taskId, row.itemId, -1));
            } else if (alt && e.key === Qt.Key_Down) {
                row.act(() => AppController.moveChecklistItem(root.taskId, row.itemId, 1));
            } else if (e.key === Qt.Key_Up) {
                row.step(-1);
            } else if (e.key === Qt.Key_Down) {
                row.step(1);
            } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_F2) {
                root.startEdit(row.itemId);
            } else if (e.key === Qt.Key_Delete) {
                // Once per press: the next item gets the keyboard, and a held
                // Del emptied the list (IDIOT-TASKS-3).
                if (e.isAutoRepeat) { e.accepted = true; return; }
                const next = root.items[row.index + 1] || root.items[row.index - 1];
                root._focusId = next ? next.id : "";
                AppController.removeChecklistItem(root.taskId, row.itemId);
            } else if (vim && e.key === Qt.Key_C && !e.modifiers) {
                if (!row.modelData.cardId) row.act(() => AppController.checklistItemToCard(root.taskId, row.itemId));
            } else if (e.key === Qt.Key_Menu) {
                itemMenu.item = row.modelData;
                itemMenu.popup(row, 0, row.height);
            } else return;
            e.accepted = true;
        }
        onEditingChanged: if (row.editing) { editField.text = row.modelData.text; editField.forceActiveFocus(); }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSm
            color: row.activeFocus ? Theme.rowHighlight : (rowHover.hovered ? Theme.panel2 : "transparent")
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        HoverHandler { id: rowHover }
        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: { itemMenu.item = row.modelData; itemMenu.popup(); }
        }

        RowLayout {
            id: rowLine
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Theme.spXl * (row.modelData.level - 1) + Theme.spXs
            spacing: Theme.spMd

            CheckMark {
                objectName: row.modelData.done ? (row.modelData.autoDone ? "cl-check-auto" : "cl-check-manual") : "cl-check-open"
                done: row.modelData.done
                auto: row.modelData.autoDone
                ClickArea {
                    label: row.modelData.text
                    tip: row.modelData.autoDone ? I18n.t("local.checklist.autoTip") : ""
                    checkable: true
                    checked: row.modelData.done
                    role: Accessible.CheckBox
                    onActivated: row.act(() => AppController.toggleChecklistItem(root.taskId, row.itemId))
                }
            }
            Text {
                id: itemText
                visible: !row.editing
                Layout.fillWidth: true
                text: row.modelData.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: row.modelData.done ? Theme.textMuted : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.strikeout: row.modelData.done
                TapHandler {
                    onTapped: row.forceActiveFocus()
                    onDoubleTapped: root.startEdit(row.itemId)
                }
            }
            DesktopField {
                id: editField
                objectName: "cl-edit"
                visible: row.editing
                Layout.fillWidth: true
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                padding: 0
                leftPadding: Theme.spXs
                background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
                // Enter keeps the text and starts the next item at this level.
                onAccepted: {
                    if (!root._here || !row.editing) return;
                    const lvl = row.modelData.level;
                    const id = row.itemId;
                    const owner = root.taskId;
                    if (!row.saveEdit()) return;
                    root._insertAfter = id;
                    root._insertLevel = lvl;
                    root._focusId = "";
                    Qt.callLater(() => {
                        if (!root._here || root.taskId !== owner) return;
                        addField.forceActiveFocus();
                        root._insertAfter = id;
                        root._insertLevel = lvl;
                    });
                }
                Keys.onEscapePressed: {
                    root._focusId = row.itemId;
                    root.finishEdit("", false);
                }
                Keys.onTabPressed: {
                    if (!root._here || !row.editing) return;
                    const id = row.itemId;
                    if (!row.saveEdit()) return;
                    root._focusId = id;
                    AppController.indentChecklistItem(root.taskId, id, 1);
                }
                onActiveFocusChanged: if (!activeFocus && row.editing) row.saveEdit()
            }
            // An item that became a card: its key, opening it.
            Text {
                objectName: "cl-card"
                visible: String(row.modelData.cardId || "").length > 0
                textFormat: Text.PlainText
                text: "→ " + row.modelData.cardId
                color: cardCA.hovered ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: cardCA
                    enabled: !!row.modelData.cardExists
                    label: parent.text
                    onActivated: root.openTask(row.modelData.cardId)
                }
            }
        }
    }

    // Open / done by hand / closed because every sub-item is done. Shapes,
    // not only colours: a square box, a square with a tick, and a round one
    // with a tick for "closed automatically".
    component CheckMark: Item {
        id: cm
        property bool done: false
        property bool auto: false
        implicitWidth: Theme.iconSize
        implicitHeight: Theme.iconSize
        onDoneChanged: canvas.requestPaint()
        onAutoChanged: canvas.requestPaint()
        Canvas {
            id: canvas
            anchors.fill: parent
            // A ticked box is filled with the accent (H2-Task / Q-Task).
            property color ink: cm.done ? Theme.accent : Theme.borderStrong
            property color tick: Theme.bg
            onInkChanged: requestPaint()
            onTickChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.reset();
                ctx.lineWidth = 1;
                ctx.strokeStyle = canvas.ink;
                ctx.fillStyle = canvas.ink;
                const w = width, h = height;
                ctx.beginPath();
                if (cm.auto) {
                    ctx.arc(w / 2, h / 2, w / 2 - 0.5, 0, Math.PI * 2);
                } else {
                    ctx.roundedRect(0.5, 0.5, w - 1, h - 1, Theme.radiusSm - 1, Theme.radiusSm - 1);
                }
                if (cm.done) ctx.fill(); else ctx.stroke();
                if (cm.done) {
                    ctx.lineWidth = 1.6;
                    ctx.strokeStyle = canvas.tick;
                    ctx.beginPath();
                    ctx.moveTo(w * 0.25, h * 0.52);
                    ctx.lineTo(w * 0.43, h * 0.7);
                    ctx.lineTo(w * 0.76, h * 0.32);
                    ctx.stroke();
                }
            }
        }
    }
}
