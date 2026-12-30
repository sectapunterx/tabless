// A person (X-Dlg-Small "Человек"): Name, What to ask and When to write,
// for "Кому написать" and @mentions. New and edit alike. The handle is made
// from the name; role, state and colour are kept as they are (they come from
// an import or from the Today rail). "Когда написать" is optional: a day, or
// a day and a time that notifies then ("завтра 15:00", "через 2 ч", "15:00"
// = today, tomorrow once today's has gone); empty clears it.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import "PopupStack.js" as PopupStack
import TodoCpp

SmallDialog {
    id: root
    objectName: "person-editor"
    parent: QQC.Overlay.overlay

    property var draft: ({})
    property bool isNew: false
    // Why the last save was refused; the dialog stays open on the draft.
    property string _error: ""
    // What the when field said when the dialog opened: unchanged, the stored
    // moment stays as it is (a time already gone is not moved to tomorrow).
    property string _initialWhen: ""
    // The when field read as it is typed: "→ завтра 15:00".
    readonly property var _when: whenField.text.trim() === root._initialWhen.trim()
                                 ? ({ ok: true, unchanged: true })
                                 : AppController.parsePingWhen(whenField.text)

    preferredWidth: Theme.px(488)
    title: I18n.t(root.isNew ? "editor.person.new" : "editor.person.edit")
    fact: [root.draft.role || "", !root.isNew && root.draft.id ? "@" + root.draft.id : "",
           root._restored ? I18n.t("person.restored") : ""].filter(Boolean).join(" · ")
    closePolicy: QQC.Popup.NoAutoClose
    QQC.Overlay.onPressed: {
        if (!root.opened || discard.visible || (!root.activeFocus && !PopupStack.isTopmost(root, QQC.Overlay.overlay))
            || !PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) return;
        // A confirmation opened during this press also receives the
        // outside press. Let the overlay finish dispatching it first.
        const key = root._key, owner = root._owner;
        Qt.callLater(() => {
            if (root.opened && !discard.visible && owner === root._owner && key === root._key) root.dismissTop();
        });
    }
    Shortcut {
        sequence: "Escape"
        autoRepeat: false
        enabled: root.opened && !discard.visible
        onActivated: root.dismissTop()
    }

    Shortcut {
        sequences: ["Ctrl+Return", "Ctrl+Enter"]
        autoRepeat: false
        enabled: root.opened && !discard.visible && root.activeFocus
                 && !nameField.input.inputMethodComposing && !questionField.input.inputMethodComposing
                 && !whenField.input.inputMethodComposing
        onActivated: root._save()
    }

    DiscardPrompt {
        id: discard
        fact: I18n.t("person.discard")
        onClosed: if (root.opened && root._returnFocus) root._returnFocus.forceActiveFocus()
    }

    property string _owner: ""
    property string _key: ""
    property string _stored: ""
    property bool _restored: false
    property Item _returnFocus: null
    property var _before: ({})
    readonly property bool dirty: nameField.text !== (root._before.name || "")
        || questionField.text !== (root._before.question || "") || whenField.text !== root._initialWhen
    function _snapshot(p) {
        return {name: p.name || "", question: p.question || "",
                when: p.state === "todo" || !p.state ? (p.when || "") : "",
                remind: p.remindAt && p.remindAt.getTime ? p.remindAt.getTime() : 0,
                timed: !!p.remindHasTime, state: p.state || "todo", owed: !!p.replyOwed};
    }
    function _checkpoint(clear = false) {
        if (!root._key || root._owner !== AppController.activeProfileId) return;
        const field = nameField.input.activeFocus ? nameField.fieldName : whenField.input.activeFocus
                    ? whenField.fieldName : questionField.fieldName;
        const cursor = nameField.input.activeFocus ? nameField.input.cursorPosition : whenField.input.activeFocus
                     ? whenField.input.cursorPosition : questionField.input.cursorPosition;
        const text = !clear && root.dirty ? JSON.stringify({before: root._before, name: nameField.text,
            question: questionField.text, when: whenField.text, field, cursor}) : "";
        if (text === root._stored) return;
        if ((AppController.captureDraftFor(root._owner, root._key).text || "") !== root._stored) return;
        if (AppController.saveCaptureDraft(root._owner, text ? {text} : {}, root._key, root._stored))
            root._stored = text;
    }
    function dismissTop(next) {
        if (discard.visible) { discard.close(); return true; }
        if (!root.dirty) {
            root._checkpoint(true);
            root.close();
            if (next) next();
            return true;
        }
        root._returnFocus = whenField.input.activeFocus ? whenField.input
            : nameField.input.activeFocus ? nameField.input : questionField.input;
        const owner = root._owner;
        discard.ask(() => {
            if (!root.visible || root._owner !== owner || AppController.activeProfileId !== owner) return;
            root._checkpoint(true);
            root.close();
            if (next) next();
        });
        return true;
    }
    Connections {
        target: AppController
        function onAboutToChangeActiveNote() { if (root.visible) root._checkpoint(); }
        function onFlushEditorsRequested() { if (root.visible) root._checkpoint(); }
        function onActiveProfileChanged() {
            if (!root.visible || root._owner === AppController.activeProfileId) return;
            discard.close();
            root.close();
        }
    }
    Connections {
        target: Qt.application
        function onAboutToQuit() { if (root.visible) root._checkpoint(); }
    }
    function showFor(initialDraft) {
        if (initialDraft && initialDraft._profileId && initialDraft._profileId !== AppController.activeProfileId) {
            AppController.showToast(I18n.t("person.inactive"));
            return;
        }
        if (root.visible && root.dirty) {
            if (!discard.visible) root.dismissTop(() => root._show(initialDraft));
            return;
        }
        root._show(initialDraft);
    }
    function _show(initialDraft) {
        root._owner = AppController.activeProfileId;
        draft = initialDraft || {};
        isNew = !!draft._isNew || !(draft.id && String(draft.id).length > 0);
        const address = root.isNew
            ? ["new", draft._contactKey || "", draft._captureHandle || "", draft.name || ""] : ["edit", draft.id];
        if (root.isNew && (draft._editorOrigin || draft.login || draft.email))
            address.push(draft._editorOrigin || "", draft.login || "", draft.email || "");
        if (root.isNew && draft._trackerAuthorScope) address.push(draft._trackerAuthorScope);
        root._key = "people/edit/" + JSON.stringify(address);
        root._stored = AppController.captureDraftFor(root._owner, root._key).text || "";
        let saved = null;
        if (root._stored) {
            try { saved = JSON.parse(root._stored); } catch (_) {}
        }
        root._restored = !!saved;
        const active = root.isNew ? null : AppController.personById(draft.id);
        root._before = saved && saved.before ? saved.before : root._snapshot(active && active.id ? active : draft);
        nameField.text = saved ? saved.name : root._before.name;
        questionField.text = saved ? saved.question : root._before.question;
        _initialWhen = root._before.when;
        whenField.text = saved ? saved.when : _initialWhen;
        _error = "";
        open();
        if (saved) {
            _restoreInput(saved.field === nameField.fieldName ? nameField.input :
                          saved.field === whenField.fieldName ? whenField.input : questionField.input, saved.cursor);
        } else if ((draft.name || "").length > 0) questionField.focusField();
        else nameField.focusField();
    }

    function _restoreInput(input, cursor) {
        input.forceActiveFocus();
        input.cursorPosition = Math.min(input.length, Math.max(0, cursor ?? input.length));
    }

    function _save() {
        if (!root.opened || discard.visible || root._owner !== AppController.activeProfileId) return;
        const name = nameField.text.trim();
        if (name.length === 0) {
            root._error = I18n.t("editor.person.err.name");
            nameField.input.forceActiveFocus();
            return;
        }
        const current = root.isNew ? root.draft : AppController.personById(root.draft.id);
        const now = root._snapshot(current), old = root._before;
        const editedName = nameField.text !== old.name, editedQuestion = questionField.text !== old.question;
        const w = root._when;
        if (!root.isNew && (!current.id || current._profileId !== root._owner
                || (editedName && now.name !== old.name && now.name !== name)
                || (editedQuestion && ((now.question !== old.question && now.question !== questionField.text.trim())
                    || (old.owed !== undefined && now.owed !== old.owed)))
                || (!w.unchanged && (now.remind !== old.remind || now.timed !== old.timed || now.state !== old.state)))) {
            root._error = I18n.t("person.staleQuestion");
            return;
        }
        let remindAt = current.remindAt || null;
        let remindHasTime = remindAt !== null && !!current.remindHasTime;
        if (!w.unchanged) {
            if (!w.ok) {
                root._error = I18n.t(w.error === "past" ? "editor.person.err.past" : "editor.person.err.when");
                whenField.input.forceActiveFocus();
                return;
            }
            remindAt = w.empty ? null : w.at;
            remindHasTime = !w.empty && !!w.hasTime;
        }
        // A time to write is an ask to write: a wait or a reply given one
        // goes back on the list.
        // A person chosen from the directory may be intentionally reactivated.
        // A later status change from another window takes precedence.
        let state = now.state === old.state ? (root.draft.state || now.state) : now.state;
        if (remindAt !== null && !w.unchanged) state = "todo";
        const d = {
            _isNew: root.isNew,
            _profileId: root.draft._profileId || root._owner,
            _contactKey: root.draft._contactKey || "",
            _createContact: !!root.draft._createContact,
            _originalId: root.isNew ? "" : (root.draft.id || ""),
            // A new person's handle comes from the name and is free by
            // construction; an existing one keeps theirs.
            id: root.isNew && !root.draft._contactKey ? AppController.suggestPersonId(name, "") : root.draft.id,
            name: editedName ? name : now.name.trim(),
            role: current.role || "",
            question: editedQuestion ? questionField.text.trim() : now.question,
            state: state,
            color: current.color || Theme.swatches[0],
            remindAt: remindAt,
            remindHasTime: remindHasTime,
            // From a tracker comment's author: kept with the person.
            _trackerAuthorScope: current._trackerAuthorScope || "",
            login: current.login || "",
            email: current.email || ""
        };
        if (!AppController.savePerson(d)) {
            root._error = I18n.t("editor.err.refused");
            return;
        }
        root._checkpoint(true);
        root.close();
    }
    onAccepted: root._save()

    DialogField {
        id: nameField
        fieldName: "pe-name"
        label: I18n.t("editor.label.name")
        onAccepted: questionField.focusField()
        onTextChanged: root._error = ""
    }
    ColumnLayout {
        id: questionField
        Layout.fillWidth: true
        spacing: Theme.spXs
        readonly property string fieldName: "pe-question"
        readonly property alias input: question
        property alias text: question.text
        function focusField() {
            question.forceActiveFocus();
            question.selectAll();
        }

        Text {
            id: questionLabel
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t(root._before.owed ? "person.ownReply" : "editor.label.question")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        QQC.ScrollView {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(Theme.px(62), Math.min(Theme.px(125), question.contentHeight + 2 * Theme.spMd))
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

            QQC.TextArea {
                id: question
                objectName: questionField.fieldName
                Accessible.name: questionLabel.text
                QQC.ContextMenu.menu: TextEditMenu { editor: question }
                textFormat: TextEdit.PlainText
                placeholderText: I18n.t("people.questionOptional")
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: TextEdit.Wrap
                color: Theme.text
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                selectionColor: Theme.accentSoft
                selectedTextColor: Theme.text
                padding: Theme.spMd
                background: FieldFrame { control: question; color: "transparent" }
                onTextChanged: root._error = ""
                Keys.onPressed: event => {
                    if (question.inputMethodComposing || (event.modifiers & Qt.ShiftModifier)) return;
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        event.accepted = true;
                        if (event.isAutoRepeat) return;
                        if (event.modifiers & Qt.ControlModifier) root._save();
                        else whenField.focusField();
                    } else if (event.key === Qt.Key_Tab && !event.modifiers) {
                        event.accepted = true;
                        whenField.focusField();
                    }
                }
            }
        }
    }
    DialogField {
        id: whenField
        fieldName: "pe-when"
        label: I18n.t("editor.label.pingWhen")
        placeholderText: I18n.t("editor.person.whenHint")
        onAccepted: root._save()
        onTextChanged: root._error = ""
    }
    // Show one error by the field. The preview also explains when a new
    // reminder will return the contact to the personal follow-up list.
    Text {
        id: whenPreview
        objectName: "pe-when-read"
        visible: text.length > 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: {
            const w = root._when;
            if (w.unchanged || w.empty) return "";
            if (!w.ok) return I18n.t(w.error === "past" ? "editor.person.err.past" : "editor.person.err.when");
            return "→ " + w.label + (w.hasTime ? "" : " · " + I18n.t("editor.person.noTime"))
                   + (w.rolled ? " · " + I18n.t("editor.person.rolled") : "")
                   + (!root.isNew && root._before.state !== "todo" ? "\n" + I18n.t("people.backToList") : "");
        }
        color: root._when.ok ? Theme.textMuted : Theme.warning
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }
    Text {
        objectName: "pe-error"
        visible: root._error.length > 0 && root._error !== whenPreview.text
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: root._error
        color: Theme.danger
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }

    buttons: [
        PillButton {
            objectName: "pe-cancel"
            text: I18n.t("common.cancel")
            onClicked: root.dismissTop()
        },
        PillButton {
            objectName: "pe-save"
            primary: true
            solid: Style.fills
            text: I18n.t(root.isNew ? "people.addContact" : "editor.btn.save")
            actionHint: text + " · " + AppController.keyText("Ctrl+Enter")
            onClicked: root._save()
        }
    ]
}
