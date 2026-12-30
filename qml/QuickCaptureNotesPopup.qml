pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp
import "PopupStack.js" as PopupStack
import "PlainText.js" as Plain

// The same note capture in the main window and the global shortcut window.
//
//  • Ctrl+Enter      → submit: on in the last note within the hour, under
//                      the same label, else a note of its own (APP-320)
//  • Enter, Shift+Enter → newline in the editor (APP-209)
//  • @<token>        → people autocomplete via MentionAutocomplete
//  • Esc             → close; the text stays as a draft for the next open,
//                      kept in settings.quickNoteDraft with its task, so a
//                      quit or a crash keeps it too (R2-069, sheet
//                      X-Oth-Capture: "Esc — черновик сохранится")
//  • "прикрепить к …" → the entry links the task ([[id]]), so the task's
//                      backlinks list it
Popup {
    PopupArrival { popup: root }
    id: root
    // Standalone it is the whole window — there is nothing behind it to
    // dim or block, so no scrim.
    modal: !root.standalone
    focus: true
    // Let the active suggestion or menu take the first Escape.
    closePolicy: Popup.NoAutoClose
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(600), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    // Standalone: hosted by CaptureWindow — see QuickCapturePopup.
    property bool standalone: false
    anchors.centerIn: root.standalone ? undefined : Overlay.overlay
    x: root.standalone ? Math.round((root.parent.width - root.width) / 2) : 0
    y: root.standalone ? Math.min(Theme.sp2xl, Math.max(Theme.spSm, (root.parent.height - height) / 2)) : 0

    Overlay.modal: ModalScrim {}
    // A press beside the popup acts like Esc and keeps the draft.
    Overlay.onPressed: if (!root.standalone && PopupStack.isTopmost(root, Overlay.overlay) && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root._maybeDiscard()

    // The note just saved, for the owner's confirmation (see QuickCapturePopup).
    signal captured(string title, string body, string taskId, var receipt)

    readonly property bool hasText: editor.text.trim().length > 0
    // The task the entry is attached to ("" = none): the one the git branch
    // names by default, or one picked from the list.
    property string attachId: ""
    // The label the note goes under (APP-320), written as its #tag.
    property string label: ""
    property bool forceNew: false
    property string _owner: ""
    property bool _restored: false
    property bool _missingTask: false
    property string _targetId: ""
    property string _originalTargetId: ""
    property bool _targetMoved: false
    function _refreshTarget() {
        const to = AppController.quickNoteDestination(root.label);
        root._target = to.title || "";
        root._targetId = to.id || "";
    }
    onLabelChanged: {
        root._refreshTarget();
        root._targetMoved = false;
        if (root.opened && root.hasText) draftTimer.restart();
    }
    onForceNewChanged: {
        root._targetMoved = false;
        if (root.opened && root.hasText) draftTimer.restart();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.visible && AppController.activeProfileId !== root._owner) root.close();
        }
        function onFlushEditorsRequested() { if (root.visible) root._keepDraft(); }
    }
    readonly property string _targetText: !root.forceNew && root._target.length > 0 ? I18n.t("quickNote.titleInto").arg(root._target)
                                                                  : I18n.t("quickNote.titleNew")
    readonly property var attachTask: root.attachId.length ? AppController.taskById(root.attachId) : ({})
    function _taskLabel(t) {
        return t ? (t.externalKey || t.title || "") : "";
    }

    function _submit() {
        if (!root.visible || !root._owner || editor.inputMethodComposing) return;
        const body = editor.text;
        if (body.trim().length === 0) {
            root.close();
            return;
        }
        if (root._owner !== AppController.activeProfileId) {
            root.close();
            return;
        }
        if (root.attachId && !AppController.taskById(root.attachId).id) {
            root._missingTask = true;
            editor.forceActiveFocus();
            return;
        }
        const entry = root.attachId.length ? body + " [[" + root.attachId + "]]" : body;
        const saved = AppController.captureNoteEntry(entry, root.label, root._owner, root._targetId, root.forceNew);
        if (!saved.id) {
            if (!root._targetMoved) root._originalTargetId = root._targetId;
            root._refreshTarget();
            root._targetMoved = true;
            editor.forceActiveFocus();
            return;
        }
        const notice = !root.forceNew && root._targetId === saved.id
            ? I18n.t("quickNote.doneInto").arg(saved.title)
            : I18n.t("quickNote.doneNew").arg(AppController.profileById(root._owner).name || "");
        editor.text = "";
        draftTimer.stop();
        AppController.setQuickNoteDraft("", "", "", root._owner);
        root._owner = "";
        at.dismiss();
        root.close();
        const line = body.trim().replace(/\s+/g, " ");
        const preview = Plain.prefix(line, 55).text;
        root.captured(notice, preview.length < line.length ? preview + "…" : preview, root.attachId, saved);
    }

    // Esc or a press beside: close, the draft kept (onOpened leaves it).
    function _maybeDiscard() {
        root.dismissTop();
    }
    function dismissTop() {
        if (at.isOpen) { at.dismiss(); return true; }
        root.close();
        return true;
    }

    // The draft outlives the app (R2-069): written a moment after typing
    // stops, so a crash keeps it, and again on close.
    function _keepDraft() {
        draftTimer.stop();
        if (root._owner) AppController.setQuickNoteDraft(editor.text, root.attachId, root.label,
            root._owner, root.forceNew, root._targetMoved ? root._originalTargetId : root._targetId);
    }
    Timer {
        id: draftTimer
        interval: 600
        onTriggered: root._keepDraft()
    }
    onAboutToHide: {
        at.dismiss();
        if (taskPicker.visible) taskPicker.close();
        if (destinationMenu.visible) destinationMenu.close();
        if (labelBox.popup.visible) labelBox.popup.close();
        if (attachMenu.visible) attachMenu.close();
        root._keepDraft();
    }
    onAttachIdChanged: {
        root._missingTask = false;
        if (root.opened && root.hasText) draftTimer.restart();
    }

    property string _target: ""
    // Opt-in timing (HEAP_PERF_LOG=1 / --perf-log): hotkey or open() to the
    // first frame that shows the popup. Logs only; a no-op otherwise.
    onAboutToShow: {
        AppController.perfMarkShown("capture-notes", contentItem);
        root._owner = AppController.activeProfileId;
        // The stored draft is the one truth (the main window and the
        // capture window each have a popup): from an earlier open, this run
        // or one before a quit, with the task it was attached to.
        const draft = AppController.quickNoteDraft();
        root._restored = !!draft.text;
        root.label = draft.label || "";
        root.forceNew = !!draft.forceNew;
        root._refreshTarget();
        root._originalTargetId = draft.targetId || "";
        root._targetMoved = root._restored && !root.forceNew && draft.targetId !== undefined && draft.targetId !== root._targetId;
        labelBox.labels = [];
        editor.text = draft.text || "";
        root.attachId = draft.text ? (draft.attachId || "") : (AppController.taskById(AppController.focusedTaskId || "").id || "");
        root._missingTask = !!root.attachId && !AppController.taskById(root.attachId).id;
        draftTimer.stop();
        at.dismiss();
    }
    onOpened: {
        editor.cursorPosition = editor.length;
        editor.forceActiveFocus();
    }

    background: ModalSurface {}

    // The label and arrow open one menu and occupy one keyboard stop.
    component MenuChoice: Item {
        id: choice
        required property string text
        property bool available: true
        signal activated()
        implicitWidth: caption.implicitWidth + (choice.available ? chevron.width + Theme.spXs : 0)
        implicitHeight: Math.max(Theme.px(26), caption.implicitHeight)
        Text {
            id: caption
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.rightMargin: choice.available ? chevron.width + Theme.spXs : 0
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: choice.text
            elide: Text.ElideMiddle
            color: choiceArea.hovered ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Icon {
            id: chevron
            visible: choice.available
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron-down"
            size: Theme.px(14)
            color: caption.color
        }
        ClickArea {
            id: choiceArea
            enabled: choice.available
            label: choice.text
            onActivated: choice.activated()
        }
    }

    // 16px all round (sheet X-Oth-Capture, R4-075).
    padding: Theme.sp2xl
    contentItem: ColumnLayout {
        spacing: Theme.spLg
        Keys.onEscapePressed: e => {
            e.accepted = true;
            if (!e.isAutoRepeat) root.dismissTop();
        }

        // The current profile and the actual destination stay visible while typing.
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Icon {
                name: "notebook"
                size: Theme.fsMd
                color: Theme.accentStrong
            }
            Text {
                visible: root.availableWidth >= Theme.px(450)
                text: I18n.t("quickNote.title")
                textFormat: Text.PlainText
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwHeading
            }
            Text {
                objectName: "quick-note-profile"
                Layout.maximumWidth: root.availableWidth * 0.36
                Layout.minimumWidth: 0
                text: I18n.t("quickNote.toSelf").arg(AppController.profileById(root._owner).name || "")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwBody
            }
            Item { Layout.fillWidth: true }
            Text {
                objectName: "quick-note-hint"
                visible: !root._targetId && root.hasText
                Layout.maximumWidth: root.availableWidth * (root.availableWidth < Theme.px(450) ? 0.56 : 0.43)
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root._restored ? I18n.t("capture.draftResumed") : I18n.t("quickNote.hintEsc")
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            MenuChoice {
                objectName: "quick-note-target"
                visible: !!root._targetId
                Layout.maximumWidth: root.availableWidth * (root.availableWidth < Theme.px(450) ? 0.56 : 0.43)
                Layout.minimumWidth: 0
                // Where it goes, before it goes there.
                text: root._targetText
                available: !!root._targetId
                onActivated: { at.dismiss(); destinationMenu.popup(); }
                AppMenu {
                    id: destinationMenu
                    AppMenuItem {
                        text: I18n.t("quickNote.titleInto").arg(root._target)
                        marked: !root.forceNew
                        onTriggered: { root.forceNew = false; root._targetMoved = false; editor.forceActiveFocus(); }
                    }
                    AppMenuItem {
                        objectName: "quick-note-force-new"
                        text: I18n.t("quickNote.titleNew")
                        marked: root.forceNew
                        onTriggered: { root.forceNew = true; editor.forceActiveFocus(); }
                    }
                }
            }
        }

        Text {
            visible: root._targetMoved || root._missingTask
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root._missingTask ? I18n.t("quickNote.detached").arg(root.attachId) : I18n.t("quickNote.changedTarget")
            wrapMode: Text.Wrap
            color: Theme.warning
            font.pixelSize: Theme.fsSm
        }

        ScrollView {
            id: editorScroll
            Layout.fillWidth: true
            Layout.minimumHeight: Theme.px(52)
            Layout.fillHeight: true
            Layout.preferredHeight: Math.max(Theme.px(76), Math.min(Theme.px(300), editor.implicitHeight))
            clip: true

            TextArea {
                id: editor
                ContextMenu.menu: TextEditMenu { editor: editor }
                objectName: "quicknote-editor"
                Accessible.name: I18n.t("quickNote.title")
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                color: Theme.text
                placeholderText: I18n.t("quickNote.placeholder")
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                leftPadding: Theme.spMd
                rightPadding: Theme.spMd
                topPadding: Theme.spMd
                bottomPadding: Theme.spMd
                background: Rectangle {
                    color: Theme.panel2
                    radius: Theme.radiusMd
                    border.width: 1
                    border.color: editor.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                }

                onTextChanged: {
                    at.refresh();
                    if (root.opened) draftTimer.restart();
                }
                onCursorPositionChanged: at.refresh()

                Keys.onPressed: (e) => {
                    if (editor.inputMethodComposing) return;
                    // ── Mention-dropdown navigation has top priority ──
                    if (at.isOpen) {
                        if (e.key === Qt.Key_Down && e.modifiers === Qt.NoModifier) {
                            at.moveSelection(+1);
                            e.accepted = true;
                            return;
                        }
                        if (e.key === Qt.Key_Up && e.modifiers === Qt.NoModifier) {
                            at.moveSelection(-1);
                            e.accepted = true;
                            return;
                        }
                        if (e.key === Qt.Key_Tab && e.modifiers === Qt.NoModifier) {
                            if (!e.isAutoRepeat) at.accept();
                            e.accepted = true;
                            return;
                        }
                        if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                            && !(e.modifiers & (Qt.ShiftModifier | Qt.ControlModifier))) {
                            if (at.accept()) {
                                e.accepted = true;
                                return;
                            }
                        }
                        if (e.key === Qt.Key_Escape) {
                            at.dismiss();
                            e.accepted = true;
                            return;
                        }
                    }

                    if (DesktopKeys.atEdge(editor, e)) return;
                    if (e.key === Qt.Key_Tab && !(e.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) && saveButton.enabled) {
                        e.accepted = true;
                        saveButton.forceActiveFocus(Qt.TabFocusReason);
                        return;
                    }
                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                        e.accepted = true;
                        if (e.isAutoRepeat && (e.modifiers & Qt.ControlModifier)) return;
                        // Ctrl+Enter → save the note (APP-209).
                        if (e.modifiers & Qt.ControlModifier) {
                            at.dismiss();
                            root._submit();
                            return;
                        }
                        // Enter and Shift+Enter → a plain "\n" (Shift+Enter
                        // in a text area is otherwise a Unicode line separator).
                        if (editor.selectedText.length > 0)
                            editor.remove(editor.selectionStart, editor.selectionEnd);
                        editor.insert(editor.cursorPosition, "\n");
                        return;
                    }

                    // Esc → close, the draft kept.
                    if (e.key === Qt.Key_Escape) {
                        if (!e.isAutoRepeat) root._maybeDiscard();
                        e.accepted = true;
                        return;
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Theme.border
        }

        GridLayout {
            id: footer
            readonly property bool narrow: root.availableWidth < Theme.px(458)
            Layout.fillWidth: true
            columns: 2
            rowSpacing: Theme.spSm
            columnSpacing: Theme.spLg
            RowLayout {
                Layout.fillWidth: true
                Layout.columnSpan: footer.narrow ? 2 : 1
                spacing: Theme.spLg
                // The common combo virtualizes the whole tag catalogue. Build
                // that list only when asked, never on a global quick-note key.
                AppComboBox {
                    id: labelBox
                    objectName: "quick-note-label"
                    Layout.maximumWidth: root.availableWidth * (footer.narrow ? 0.4 : 0.25)
                    Layout.preferredWidth: Math.max(Theme.px(100), implicitContentWidth + Theme.px(38))
                    property var labels: []
                    model: [I18n.t("quickNote.labelNone")].concat(labelBox.labels)
                    currentIndex: root.label ? 1 + labelBox.labels.indexOf(root.label) : 0
                    displayText: root.label ? I18n.t("quickNote.labelIs").arg(root.label) : I18n.t("quickNote.label")
                    Accessible.name: displayText
                    compact: true
                    onActivated: index => {
                        root.label = index > 0 ? labelBox.labels[index - 1] : "";
                        editor.forceActiveFocus();
                    }
                    Connections {
                        target: labelBox.popup
                        function onAboutToShow() {
                            at.dismiss();
                            const choices = Array.from(AppController.noteLabels());
                            if (root.label && !choices.includes(root.label)) choices.unshift(root.label);
                            labelBox.labels = choices;
                        }
                    }
                }
                MenuChoice {
                    id: attachButton
                    objectName: "quick-note-attach"
                    Layout.maximumWidth: Math.max(0, root.availableWidth - labelBox.Layout.maximumWidth
                        - (footer.narrow ? 0 : saveButton.implicitWidth + footer.columnSpacing) - footer.columnSpacing)
                    text: root.attachId.length ? I18n.t("quickNote.attachTo").arg(root._taskLabel(root.attachTask) || root.attachId)
                                               : I18n.t("quickNote.attach")
                    onActivated: { at.dismiss(); attachMenu.openList(); }
                    AppMenu {
                        id: attachMenu
                        property var tasks: []
                        function openList() {
                            const out = [];
                            const seen = {};
                            const add = (t) => { if (t && t.id && !seen[t.id] && out.length < 8) { seen[t.id] = true; out.push(t); } };
                            if (AppController.focusedTaskId) add(AppController.taskById(AppController.focusedTaskId));
                            if (root.attachId.length) add(root.attachTask);
                            const day = AppController.todayData(new Date(), false);
                            (day.inProgress || []).forEach(t => add(AppController.taskById(t.id)));
                            attachMenu.tasks = out;
                            attachMenu.popup();
                        }
                        Instantiator {
                            model: attachMenu.tasks
                            delegate: AppMenuItem {
                                id: attachRow
                                required property var modelData
                                text: (attachRow.modelData.externalKey ? attachRow.modelData.externalKey + " · " : "") + (attachRow.modelData.title || "")
                                marked: attachRow.modelData.id === root.attachId
                                onTriggered: { root.attachId = attachRow.modelData.id; editor.forceActiveFocus(); }
                            }
                            onObjectAdded: (index, object) => attachMenu.insertItem(index, object)
                            onObjectRemoved: (index, object) => attachMenu.removeItem(object)
                        }
                        AppMenuSeparator { visible: attachMenu.tasks.length > 0 }
                        AppMenuItem {
                            objectName: "quick-note-attach-choose"
                            text: I18n.t("quickNote.chooseTask")
                            onTriggered: Qt.callLater(() => { if (root.opened) taskPicker.showAt(attachButton); })
                        }
                        AppMenuItem {
                            objectName: "quick-note-attach-none"
                            text: I18n.t("quickNote.attachNone")
                            marked: root.attachId.length === 0
                            onTriggered: { root.attachId = ""; editor.forceActiveFocus(); }
                        }
                    }
                }
                Item { Layout.fillWidth: true }
            }
            PillButton {
                id: saveButton
                objectName: "quick-note-save"
                Layout.columnSpan: footer.narrow ? 2 : 1
                Layout.alignment: Qt.AlignRight
                primary: true
                enabled: root.hasText
                text: I18n.t(!root.forceNew && root._targetId ? "quickNote.append" : "quickNote.record")
                keyHint: root.availableWidth >= Theme.px(225) ? AppController.keyText("Ctrl+Enter") : ""
                onClicked: root._submit()
            }
        }
    }

    WorkItemPicker {
        id: taskPicker
        objectName: "quick-note-task-picker"
        selectedId: root.attachId
        onPicked: id => {
            root.attachId = id;
            editor.forceActiveFocus();
        }
    }

    MentionAutocomplete {
        id: at
        target: editor
        // The text goes into a note, where the editor writes @Name_Like_This;
        // an id-style @o.t for the same person read as somebody else.
        insertNames: true
    }
}
