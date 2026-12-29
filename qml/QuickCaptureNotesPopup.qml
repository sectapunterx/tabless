pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp
import "PopupStack.js" as PopupStack

// Quick-capture popup for Notes — triggered by Ctrl+Shift+N.
//
//  • Ctrl+Enter      → submit: on in the last note within the hour, under
//                      the same label, else a note of its own (APP-320)
//  • Enter, Shift+Enter → newline in the editor (APP-209: the same keys
//                      as the task capture)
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
    // We own all key handling (the discard-confirm flow needs to intercept
    // Esc), so the popup must NOT auto-close on Escape.
    closePolicy: Popup.NoAutoClose
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(600), Overlay.overlay)
    // Standalone: hosted by CaptureWindow — see QuickCapturePopup.
    property bool standalone: false
    anchors.centerIn: root.standalone ? undefined : Overlay.overlay
    x: root.standalone ? Math.round((root.parent.width - root.width) / 2) : 0
    y: root.standalone ? Theme.sp2xl : 0

    Overlay.modal: ModalScrim {}
    // A press beside the popup acts like Esc (APP-126): close when empty,
    // otherwise ask before dropping the text. See PopupStack.js.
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
    property string _targetId: ""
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
    }
    readonly property string _targetText: !root.forceNew && root._target.length > 0 ? I18n.t("quickNote.titleInto").arg(root._target)
                                                                  : I18n.t("quickNote.titleNew")
    readonly property var attachTask: root.attachId.length ? AppController.taskById(root.attachId) : ({})
    function _taskLabel(t) {
        return t ? (t.externalKey || t.title || "") : "";
    }

    function _submit() {
        const body = editor.text;
        if (body.trim().length === 0) {
            root.close();
            return;
        }
        if (root._owner !== AppController.activeProfileId) {
            root.close();
            return;
        }
        const entry = root.attachId.length ? body.replace(/\s+$/, "") + " [[" + root.attachId + "]]" : body;
        const saved = AppController.captureNoteEntry(entry, root.label, root._owner, root._targetId, root.forceNew);
        if (!saved.id) {
            root._refreshTarget();
            root._targetMoved = true;
            return;
        }
        editor.text = "";
        draftTimer.stop();
        AppController.setQuickNoteDraft("", "", "", root._owner);
        at.dismiss();
        root.close();
        const flat = body.trim().replace(/\s+/g, " ");
        root.captured(I18n.t("quickNote.doneInto").arg(saved.title), flat.length > 140 ? flat.substring(0, 139) + "…" : flat, root.attachId, saved);
    }

    // Esc or a press beside: close, the draft kept (onOpened leaves it).
    function _maybeDiscard() {
        at.dismiss();
        root.close();
    }

    // The draft outlives the app (R2-069): written a moment after typing
    // stops, so a crash keeps it, and again on close.
    function _keepDraft() {
        draftTimer.stop();
        if (root._owner) AppController.setQuickNoteDraft(editor.text, root.attachId, root.label, root._owner, root.forceNew);
    }
    Timer {
        id: draftTimer
        interval: 600
        onTriggered: root._keepDraft()
    }
    onAboutToHide: {
        at.dismiss();
        root._keepDraft();
    }
    onAttachIdChanged: if (root.opened && root.hasText) draftTimer.restart()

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
        root.label = draft.label || "";
        root.forceNew = !!draft.forceNew;
        root._refreshTarget();
        root._targetMoved = false;
        editor.text = draft.text || "";
        root.attachId = draft.text ? (draft.attachId || "") : (AppController.taskById(AppController.focusedTaskId || "").id || "");
        draftTimer.stop();
        at.dismiss();
    }
    onOpened: {
        editor.cursorPosition = editor.length;
        editor.forceActiveFocus();
    }

    background: ModalSurface {}

    // 16px all round (sheet X-Oth-Capture, R4-075).
    padding: Theme.sp2xl
    contentItem: ColumnLayout {
        spacing: Theme.spSm

        // "Tabless  быстрая заметка → «Входящие»   прикрепить к APP-101 ▾"
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Item {
                Layout.preferredWidth: qnLogo.implicitWidth
                Layout.preferredHeight: qnLogo.height
                BrandLogo {
                    id: qnLogo
                    anchors.verticalCenter: parent.verticalCenter
                    variant: "wordmark"
                    theme: Theme.dark ? "dark" : "light"
                    height: Theme.fsSm
                }
            }
            Text {
                objectName: "quick-note-target"
                Layout.fillWidth: true
                // Where it goes, before it goes there.
                textFormat: Text.PlainText
                text: root._targetText + (root._targetId ? " ▾" : "")
                elide: Text.ElideMiddle
                ClickArea {
                    enabled: !!root._targetId
                    label: root._targetText
                    onActivated: destinationMenu.popup()
                }
                AppMenu {
                    id: destinationMenu
                    AppMenuItem {
                        text: I18n.t("quickNote.titleInto").arg(root._target)
                        marked: !root.forceNew
                        onTriggered: { root.forceNew = false; editor.forceActiveFocus(); }
                    }
                    AppMenuItem {
                        objectName: "quick-note-force-new"
                        text: I18n.t("quickNote.titleNew")
                        marked: root.forceNew
                        onTriggered: { root.forceNew = true; editor.forceActiveFocus(); }
                    }
                }
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            // "метка: hr ▾": the label the note goes under (APP-320).
            Text {
                objectName: "quick-note-label"
                textFormat: Text.PlainText
                text: (root.label.length ? I18n.t("quickNote.labelIs").arg(root.label) : I18n.t("quickNote.label")) + " ▾"
                color: labelCA.hovered ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: labelCA
                    label: I18n.t("quickNote.label")
                    onActivated: labelMenu.openList()
                }
                AppMenu {
                    id: labelMenu
                    objectName: "quick-note-label-menu"
                    property var labels: []
                    function openList() {
                        labelMenu.labels = AppController.noteLabels().slice(0, 10);
                        labelMenu.popup();
                    }
                    Instantiator {
                        model: labelMenu.labels
                        delegate: AppMenuItem {
                            id: labelRow
                            required property string modelData
                            text: "#" + labelRow.modelData
                            marked: labelRow.modelData === root.label
                            onTriggered: { root.label = labelRow.modelData; editor.forceActiveFocus(); }
                        }
                        onObjectAdded: (index, object) => labelMenu.insertItem(index, object)
                        onObjectRemoved: (index, object) => labelMenu.removeItem(object)
                    }
                    AppMenuSeparator {}
                    AppMenuItem {
                        objectName: "quick-note-label-none"
                        text: I18n.t("quickNote.labelNone")
                        marked: root.label.length === 0
                        onTriggered: { root.label = ""; editor.forceActiveFocus(); }
                    }
                }
            }
            Text {
                objectName: "quick-note-attach"
                Layout.maximumWidth: root.width * 0.3
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: (root.attachId.length ? I18n.t("quickNote.attachTo").arg(root._taskLabel(root.attachTask))
                                            : I18n.t("quickNote.attach")) + " ▾"
                color: attachCA.hovered ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: attachCA
                    label: I18n.t("quickNote.attach")
                    onActivated: attachMenu.openList()
                }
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
                        objectName: "quick-note-attach-none"
                        text: I18n.t("quickNote.attachNone")
                        marked: root.attachId.length === 0
                        onTriggered: { root.attachId = ""; editor.forceActiveFocus(); }
                    }
                }
            }
        }

        Text {
            visible: root._targetMoved
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("quickNote.changedTarget")
            wrapMode: Text.Wrap
            color: Theme.warning
            font.pixelSize: Theme.fsSm
        }

        ScrollView {
            id: editorScroll
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(Theme.px(90), Math.min(Theme.px(240), editor.implicitHeight))
            clip: true

            TextArea {
                id: editor
                ContextMenu.menu: TextEditMenu { editor: editor }
                objectName: "quicknote-editor"
                wrapMode: TextEdit.Wrap
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: Theme.text
                placeholderText: I18n.t("quickNote.placeholder")
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                leftPadding: 0
                rightPadding: 0
                background: Item {}

                onTextChanged: {
                    at.refresh();
                    if (root.opened) draftTimer.restart();
                }
                onCursorPositionChanged: at.refresh()

                Keys.onPressed: (e) => {
                    // ── Mention-dropdown navigation has top priority ──
                    if (at.isOpen) {
                        if (e.key === Qt.Key_Down) {
                            at.moveSelection(+1);
                            e.accepted = true;
                            return;
                        }
                        if (e.key === Qt.Key_Up) {
                            at.moveSelection(-1);
                            e.accepted = true;
                            return;
                        }
                        if (e.key === Qt.Key_Tab) {
                            if (at.accept()) {
                                e.accepted = true;
                                return;
                            }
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
                        root._maybeDiscard();
                        e.accepted = true;
                        return;
                    }
                }
            }
        }

        // The keys, no buttons: two hints side by side (sheet X-Oth-Capture).
        Row {
            objectName: "quick-note-hint"
            Layout.fillWidth: true
            spacing: Theme.sp2xl
            Repeater {
                model: ["quickNote.hint", "quickNote.hintEsc"]
                delegate: Text {
                    required property string modelData
                    textFormat: Text.PlainText
                    text: I18n.t(modelData)
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
            }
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
