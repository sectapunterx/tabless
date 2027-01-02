pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "TaskFormDraft.js" as Form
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
    signal revealRequested(Item field)
    // Tab / Shift+Tab in the add field: the document moves the keyboard on.
    signal tabOut(bool forward)

    // A QVariantList model rebuilds every delegate when reassigned. Keep
    // the editing row mounted across timer ticks and incoming tracker data.
    property var items: []
    property var _rowOrigin: ({})
    property var _rowForm: null
    property string _rowDraft: ""
    property bool _finishing: false
    function reloadItems() {
        if (root._editId || root._finishing) return;
        root.items = root.taskId ? AppController.taskChecklist(root.taskId) : [];
    }
    onRevChanged: root.reloadItems()
    function startEdit(id: string, resume) {
        if (!root._here || root._editId) return;
        const row = root.items.find(item => item.id === id);
        if (!row) return;
        root._rowOrigin = Object.assign({}, root.planInput,
            { itemId: id, itemText: row.text, cardId: row.cardId || "" });
        root._rowForm = Form.context(AppController, root.taskId, "checkrow", id);
        const draft = Form.snapshot(AppController, root._rowForm);
        root._rowDraft = draft.text || row.text;
        const stamp = Qt.md5(JSON.stringify([row.text, row.cardId || ""]));
        if (draft.origin && draft.origin !== stamp && resume !== stamp) {
            const resumeRow = resumePrompt.obtain();
            resumeRow.stamp = stamp;
            resumeRow.open();
            return;
        }
        root._editId = id;
    }
    PopupSlot {
        id: resumePrompt
        host: root
        factory: SmallDialog {
            id: resumeRow
            objectName: "cl-resume-row"
            property string stamp: ""
            title: I18n.t("ticket.step.changed")
            fact: root._rowDraft
            buttons: [
                PillButton {
                    text: I18n.t("ticket.draft.clear")
                    onClicked: {
                        if (Form.current(AppController, root._rowForm))
                            Form.clear(AppController, root._rowForm, root._rowDraft);
                        resumeRow.close();
                    }
                },
                PillButton {
                    text: I18n.t("ticket.draft.resume")
                    primary: true
                    onClicked: {
                        resumeRow.close();
                        if (Form.current(AppController, root._rowForm))
                            root.startEdit(root._rowOrigin.itemId, resumeRow.stamp);
                    }
                }
            ]
        }
    }
    function finishEdit(text: string, commit: bool): bool {
        if (root._finishing || !root._editId) return false;
        root._finishing = true;
        const original = root._rowOrigin;
        root._editId = "";
        root._rowOrigin = ({});
        const form = root._rowForm;
        root._rowForm = null;
        root._rowDraft = "";
        const ok = !commit || AppController.saveTaskInput(root.taskId, original, text);
        if ((commit && ok) || text === original.itemText) Form.clear(AppController, form);
        else if (!commit || !root.planInput.conflict)
            Form.store(AppController, form, text, Qt.md5(JSON.stringify([original.itemText, original.cardId])));
        else Form.clear(AppController, form);
        root._finishing = false;
        root.reloadItems();
        return ok;
    }
    readonly property int doneCount: root.items.filter(i => i.done).length
    property bool textMode: false
    // The row to give the keyboard back to after the list is rebuilt.
    property string _focusId: ""
    signal stepVisited()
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
    function handleBack() {
        if (!root._here) return false;
        if (itemOptions.visible) { itemOptions.close(); return true; }
        if (root._editId) {
            root._focusId = root._editId;
            root.finishEdit(root._rowDraft, false);
        } else if (root.textMode) {
            root.saveText();
            root.textMode = false;
            tmCA.forceActiveFocus(Qt.OtherFocusReason);
        } else if (addField.activeFocus || root.adding) {
            root.saveStep();
            root._insertAfter = "";
            root._insertLevel = 1;
            root.adding = false;
            root.forceActiveFocus(Qt.OtherFocusReason);
        } else return false;
        return true;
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
        root._rowForm = null;
        root._rowDraft = "";
        root._insertAfter = "";
        root._insertLevel = 1;
        root.adding = false;
        root.textMode = false;
        resumePrompt.close();
        itemOptions.close();
        if (itemOptions.instance) itemOptions.instance.item = ({});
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
    function focusAdd() { addField.forceActiveFocus(); root.revealRequested(addField); }
    function markInput() {
        return addField.text ? Object.assign(WorkContext.caret(addField), {draft:true}) : {};
    }

    // Drawn as part of the body (DG-062, H2-Task): a "План" heading in the
    // body's type, the steps as checkbox rows, nothing else at rest. Hidden
    // whole while there are no steps, until "+ свойство → План" asks for it.
    property bool adding: false
    readonly property bool _shown: root.items.length > 0 || root.adding || root.textMode || addField.activeFocus
                                   || !!addField.text || !!root.planInput.conflict || !!root.stepInput.conflict
    visible: root._shown
    function startAdding(mark) {
        if (root.textMode) root.handleBack();
        root.adding = true;
        const owner = root._owner;
        Qt.callLater(() => {
            if (!root._here || !root.adding || root.taskId !== owner) return;
            root.focusAdd();
            if (mark && mark.draft) WorkContext.restoreCaret(addField, mark);
        });
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.spLg
        Layout.bottomMargin: Theme.spXs
        spacing: Theme.spLg
        Text {
            objectName: "cl-heading"
            Layout.minimumWidth: 0
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t("local.checklist")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            objectName: "cl-progress"
            visible: !root.textMode && root.items.length > 0
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.smart.count").arg(root.doneCount).arg(root.items.length)
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.features: Theme.tabularNums
            color: Theme.textMuted
        }
        Item { Layout.fillWidth: true }
        // Keep this keyboard action reachable even before a mouse move.
        Text {
            objectName: "cl-text-mode"
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            Layout.minimumHeight: Theme.px(24)
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: root.textMode ? I18n.t("local.checklist.asList") : I18n.t("local.checklist.asText")
            color: tmCA.hovered || tmCA.keyboardFocused ? Theme.text : Theme.textMuted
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
        onCursorRectangleChanged: if (activeFocus) root.revealRequested(addField)
        Keys.onPressed: (event) => { DesktopKeys.atEdge(addField, event); }
        QQC.ContextMenu.menu: TextEditMenu { editor: addField }
        objectName: "cl-add"
        visible: !root.textMode
        Layout.fillWidth: true
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.PlainText
        placeholderText: activeFocus ? I18n.t("local.checklist.addPh") : I18n.t("local.checklist.add")
        placeholderTextColor: activeFocus ? Theme.textMuted : Theme.link
        Accessible.name: I18n.t("local.checklist.add")
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsLg
        leftPadding: Theme.iconSize + Theme.spMd + Theme.spXs
        topPadding: Theme.spSm
        bottomPadding: Theme.spSm
        background: Rectangle {
            radius: Theme.radiusMd
            color: addField.activeFocus ? Theme.surfaceCard : "transparent"
            border.width: addField.activeFocus ? 1 : 0
            border.color: Theme.focusRing
            Icon {
                x: Theme.spXs
                y: addField.topPadding + Theme.spXs
                name: "plus"
                size: Theme.iconSize
                color: addField.activeFocus ? Theme.textMuted : Theme.link
            }
        }
        function submit() {
            if (!root._here || addField.text.trim().length === 0 || root.stepInput.conflict) return;
            if (root._stepOrigin.value !== root.stepInput.value) { root.saveStep(); return; }
            const id = AppController.addChecklistItems(root.taskId, root._insertAfter, addField.text, root._insertLevel);
            if (!id) return;
            addField.text = "";
            root.saveStep();
            if (root._insertAfter.length > 0) root._insertAfter = id;
        }
        function enter(event) {
            event.accepted = !(event.modifiers & Qt.ShiftModifier) && !addField.inputMethodComposing;
            if (event.accepted && !event.isAutoRepeat) addField.submit();
        }
        Keys.onReturnPressed: (event) => addField.enter(event)
        Keys.onEnterPressed: (event) => addField.enter(event)
        Keys.onEscapePressed: root.handleBack()
        // Tab moves on, as on a row: it typed a tab into the field for ever,
        // and Done was out of reach by Tab (F2-REG-1).
        Keys.onTabPressed: (e) => { root.tabOut(true); e.accepted = true; }
        Keys.onBacktabPressed: (e) => { root.tabOut(false); e.accepted = true; }
        Keys.onUpPressed: (e) => {
            if (addField.text.length === 0 && root.items.length > 0) root.focusItem(root.items[root.items.length - 1].id);
            else e.accepted = false;
        }
        onCursorPositionChanged: if (activeFocus) root.stepVisited()
        onActiveFocusChanged: if (activeFocus) {
            root._focusId = "";
            root.stepVisited();
        } else {
            root.saveStep();
            root._insertAfter = "";
            root._insertLevel = 1;
            root.adding = false;
        }
    }

    // ── the list as text ──
    QQC.TextArea {
        id: textArea
        onCursorRectangleChanged: if (activeFocus) root.revealRequested(textArea)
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
        Keys.onEscapePressed: root.handleBack()
        onActiveFocusChanged: if (!activeFocus) root.saveText()
    }

    PopupSlot {
        id: itemOptions
        host: root
        factory: AppMenu {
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
        onActiveFocusChanged: if (activeFocus) {
            root._focusId = row.itemId;
            root.stepVisited();
            root.revealRequested(row);
        }

        function act(fn) { root._focusId = row.itemId; root.stepVisited(); fn(); }
        function saveEdit(): bool {
            return root._here && row.editing && root.finishEdit(editField.text, true);
        }

        // The keymap's keys that mean something else on an item (Main asks
        // here first): d ticks this item, not the whole task; j / k walk the
        // items, as the arrows do; u undoes (A4-15: d closed the task, j did
        // nothing, u was dead while Ctrl+Z worked).
        readonly property var claimedKeys: ["task.done", "task.rename", "board.cursorDown", "board.cursorUp", "undo"]
        function runClaimed(id) {
            if (row.editing) return false;
            if (id === "task.rename") { root.startEdit(row.itemId); return true; }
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
            } else if (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier))) {
                const itemMenu = itemOptions.obtain();
                itemMenu.item = row.modelData;
                itemMenu.popup(row, 0, row.height);
            } else return;
            e.accepted = true;
        }
        onEditingChanged: if (row.editing) {
            editField.text = root._rowDraft;
            editField.forceActiveFocus();
            editField.cursorPosition = editField.length;
            root.revealRequested(row);
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSm
            color: row.activeFocus ? Theme.rowHighlight : (rowHover.hovered ? Theme.panel2 : "transparent")
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        HoverHandler { id: rowHover }
        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: {
                const menu = itemOptions.obtain();
                menu.item = row.modelData;
                menu.popup();
            }
        }

        RowLayout {
            id: rowLine
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Math.min(row.width * 0.3, Theme.spXl * (row.modelData.level - 1)) + Theme.spXs
            spacing: Theme.spMd

            ChecklistMark {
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
                onTextChanged: if (row.editing) root._rowDraft = editField.text
                Keys.onEscapePressed: root.handleBack()
                function indent(direction) {
                    if (!root._here || !row.editing) return;
                    const id = row.itemId;
                    if (!row.saveEdit()) return;
                    root._focusId = id;
                    AppController.indentChecklistItem(root.taskId, id, direction);
                }
                Keys.onTabPressed: editField.indent(1)
                Keys.onBacktabPressed: editField.indent(-1)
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
}
