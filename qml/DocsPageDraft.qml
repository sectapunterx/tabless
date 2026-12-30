pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// An uncommitted page belongs to this editor only. Escape and Cancel never
// insert, delete or rename a model row.
ColumnLayout {
    id: root
    objectName: "docs-page-draft"
    property var pages: []
    readonly property alias contentEditor: bodyField
    signal pasteRequested()
    property string pageId: ""
    readonly property bool editing: pageId.length > 0
    property string _originalBody: ""
    property string _editorBody: ""
    property string _originalTitle: ""
    property string _heading: ""
    property bool _committed: false
    property string _initialParent: ""
    property bool _saveCopy: false
    property string _error: ""
    readonly property bool dirty: !root._committed && (nameField.text !== root._originalTitle
        || bodyField.text !== root._editorBody
        || String(parentField.currentValue || "") !== root._initialParent)
    signal committed(string id)
    signal cancelled()
    // Keep room for the body when the calendar or profile panel leaves
    // only a few hundred logical pixels of vertical space.
    readonly property bool compact: root.height < Theme.px(525) || root.width < Theme.px(430)
    readonly property bool canChooseParent: parentField.count > 1 || parentField.currentIndex < 0
    spacing: root.compact ? Theme.spSm : Theme.spLg

    function snapshot() {
        return { id: root.pageId, original: root._originalTitle, title: nameField.text,
                 body: bodyField.text, parent: String(parentField.currentValue || ""),
                 initialParent: root._initialParent, source: root._originalBody,
                 editor: root._editorBody, heading: root._heading, copy: root._saveCopy,
                 cursor: bodyField.cursorPosition, bodyFocused: root._bodyFocused };
    }
    function restore(state) {
        root.start(state.id, state.original, state.parent, false);
        root._initialParent = state.initialParent;
        root._originalBody = state.source;
        root._editorBody = state.editor;
        root._heading = state.heading;
        nameField.text = state.title;
        bodyField.text = state.body;
        bodyField.cursorPosition = Math.min(bodyField.length, state.cursor || 0);
        root._bodyFocused = !!state.bodyFocused;
        root._saveCopy = !!state.copy;
        if (root._saveCopy) root._error = I18n.t("docs.pageChanged");
    }
    // Keep the choice stable when the tree is refreshed in the background.
    // Pages are in preorder, so skip the current page and its entire branch.
    function locations(parentId) {
        const choices = [{ id: "", name: I18n.t("docs.pageRoot") }];
        let skip = -1;
        for (const p of root.pages) {
            if (skip >= 0 && p.depth > skip) continue;
            skip = -1;
            if (p.id === root.pageId) { skip = p.depth; continue; }
            choices.push({ id: p.id, name: p.path || p.name });
        }
        parentField.model = choices;
        const idx = choices.findIndex(p => p.id === parentId);
        parentField.currentIndex = idx;
        if (idx < 0) root._error = I18n.t("docs.parentChanged");
    }
    function start(id, title, parentId, focusField) {
        root._committed = false;
        root._bodyFocused = false;
        root._saveCopy = false;
        root._error = "";
        root.pageId = id;
        root._originalTitle = title;
        root._originalBody = id ? AppController.docPageBody(id) : "";
        const head = root._originalBody.match(/^# ([^\r\n]*)(\r?\n(?:\r?\n)?|$)/);
        const hasHeading = head && head[1] === title;
        root._heading = hasHeading ? head[0] : "";
        nameField.text = title;
        bodyField.text = root._originalBody.slice(root._heading.length);
        root._editorBody = bodyField.text;
        bodyField.cursorPosition = 0;
        root.locations(parentId);
        root._initialParent = parentId;
        if (focusField !== false) {
            root.focusTitle();
            nameField.selectAll();
        }
    }
    function focusTitle() { nameField.forceActiveFocus(); }
    property bool _bodyFocused: false
    function resume() {
        if (root._bodyFocused) bodyField.forceActiveFocus();
        else root.focusTitle();
    }
    function commit() {
        if (root._committed || !root.visible || nameField.inputMethodComposing || bodyField.inputMethodComposing) return;
        const title = nameField.text.trim();
        if (!title) { nameField.forceActiveFocus(); return; }
        const parentId = parentField.currentValue || "";
        const pages = AppController.docPages;
        const edit = root.editing && !root._saveCopy;
        if (edit) {
            const row = pages.indexOfId(root.pageId);
            if (row < 0 || AppController.docPageBody(root.pageId) !== root._originalBody
                    || pages.data(pages.index(row, 0), pages.roleOf("title")) !== root._originalTitle
                    || String(pages.data(pages.index(row, 0), pages.roleOf("parentId")) || "") !== root._initialParent) {
                root._error = I18n.t("docs.pageChanged");
                root._saveCopy = true;
                return;
            }
        }
        if (parentField.currentIndex < 0 || !AppController.validDocParent(edit ? root.pageId : "", parentId)) {
            root._error = I18n.t("docs.parentChanged");
            root.locations(null);
            parentField.forceActiveFocus();
            return;
        }
        // A pre-existing page can be plain Markdown with no title heading.
        // Only rewrite the heading that was generated for this page.
        const content = root._editorBody === bodyField.text ? root._originalBody.slice(root._heading.length) : bodyField.text;
        const end = root._heading.slice(2 + root._originalTitle.length) || (content || !root.editing ? "\n\n" : "");
        const body = (!root.editing || root._heading ? "# " + title + end : "") + content;
        let id = root.pageId;
        AppController.beginUndoGroup(I18n.t("editor.undo.save").arg(title));
        try {
            if (!edit) id = AppController.newDocPage(title, parentId);
            if (!id) return;
            if (edit && parentId !== root._initialParent) AppController.moveDocPage(id, parentId, "");
            if (edit && title !== root._originalTitle) AppController.renameDocPage(id, title);
            if (body !== AppController.docPageBody(id)) AppController.setDocPageBody(id, body);
        } finally {
            AppController.endUndoGroup();
        }
        root._committed = true;
        root.committed(id);
    }
    Keys.onShortcutOverride: e => {
        if (e.key === Qt.Key_Escape && !nameField.inputMethodComposing && !bodyField.inputMethodComposing)
            e.accepted = true;
    }
    Keys.onEscapePressed: e => {
        e.accepted = !nameField.inputMethodComposing && !bodyField.inputMethodComposing;
        if (e.accepted && !e.isAutoRepeat) root.cancelled();
    }

    RowLayout {
        visible: !root.compact || root.canChooseParent
        Layout.fillWidth: true
        spacing: Theme.spMd
        Text {
            visible: !root.compact
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: I18n.t(root.editing ? "docs.editPage" : "docs.newPage")
            textFormat: Text.PlainText
            color: Theme.textStrong
            font.family: Theme.fontDisplay
            font.weight: Theme.fwHeading
            font.pixelSize: Theme.fsXl
            elide: Text.ElideRight
            Accessible.role: Accessible.Heading
        }
        Text {
            visible: root.canChooseParent && root.width >= Theme.px(705)
            text: I18n.t("docs.pageLocation")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        AppComboBox {
            id: parentField
            objectName: "docs-page-parent"
            visible: root.canChooseParent
            Layout.fillWidth: root.compact
            Layout.minimumWidth: 0
            Layout.preferredWidth: Math.min(Theme.px(320), root.width * 0.48)
            Accessible.name: I18n.t("docs.pageLocation")
            textRole: "name"
            valueRole: "id"
            onActivated: root._error = root._saveCopy ? I18n.t("docs.pageChanged") : ""
        }
    }
    DesktopField {
        id: nameField
        objectName: "docs-page-name"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Accessible.name: placeholderText
        placeholderText: I18n.t("docs.pageName")
        color: Theme.text
        placeholderTextColor: Theme.textMuted
        background: FieldFrame {
            color: Theme.surfaceCard
            border.color: focused ? Theme.focusRing : Theme.border
        }
        padding: Theme.spLg
        font.family: Theme.fontUi
        font.pixelSize: root.compact ? Theme.fsLg : Theme.fsXl
        font.weight: Theme.fwTitle
        onActiveFocusChanged: if (activeFocus) root._bodyFocused = false
        Keys.onPressed: e => {
            if (nameField.inputMethodComposing || (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter)) return;
            e.accepted = true;
            if (e.isAutoRepeat) return;
            if (e.modifiers & Qt.ControlModifier) root.commit();
            else bodyField.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    Text {
        objectName: "docs-page-error"
        visible: root._error.length > 0
        Layout.fillWidth: true
        color: Theme.danger
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        text: root._error
        wrapMode: Text.Wrap
    }
    QQC.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Theme.px(240)
        Layout.minimumHeight: Theme.px(58)
        clip: true
        background: FieldFrame {
            control: bodyField
            color: Theme.surfaceCard
            border.color: focused ? Theme.focusRing : Theme.border
        }
        QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
        QQC.TextArea {
            id: bodyField
            selectByMouse: true
            objectName: "docs-page-content"
            onActiveFocusChanged: if (activeFocus) root._bodyFocused = true
            QQC.ContextMenu.menu: TextEditMenu {
                editor: bodyField
                interceptPaste: true
                onPasteRequested: root.pasteRequested()
            }
            placeholderText: I18n.t("docs.pageText")
            Accessible.name: placeholderText
            textFormat: TextEdit.PlainText
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: TextEdit.Wrap
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            padding: root.compact ? Theme.spLg : Theme.sp2xl
            background: Item {}
            cursorDelegate: TextCaret { field: bodyField }
            Keys.onPressed: (e) => {
                if (bodyField.inputMethodComposing || DesktopKeys.atEdge(bodyField, e)) return;
                if (e.matches(StandardKey.Paste)) {
                    e.accepted = true;
                    root.pasteRequested();
                    return;
                }
                if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) {
                    e.accepted = true;
                    if (!e.isAutoRepeat) root.commit();
                }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        PillButton { objectName: "docs-page-cancel"; text: I18n.t("common.cancel"); onClicked: root.cancelled() }
        PillButton {
            objectName: "docs-page-save"
            text: I18n.t(root._saveCopy ? "docs.saveCopy" : root.editing ? "common.save" : "docs.createPage")
            keyHint: root.width > Theme.px(410) ? AppController.keyText("Ctrl+Enter") : ""
            enabled: parentField.currentIndex >= 0 && nameField.text.trim().length > 0
            primary: true
            onClicked: root.commit()
        }
    }
}
