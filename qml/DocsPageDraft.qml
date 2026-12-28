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
    property string pageId: ""
    readonly property bool editing: pageId.length > 0
    property string _originalBody: ""
    property string _editorBody: ""
    property string _originalTitle: ""
    property string _heading: ""
    property bool _committed: false
    property string _initialParent: ""
    readonly property bool dirty: !root._committed && (nameField.text !== root._originalTitle
        || bodyField.text !== root._editorBody
        || (!root.editing && String(parentField.currentValue || "") !== root._initialParent))
    signal committed(string id)
    signal cancelled()
    spacing: Theme.spLg

    function snapshot() {
        return { id: root.pageId, original: root._originalTitle, title: nameField.text,
                 body: bodyField.text, parent: String(parentField.currentValue || ""),
                 initialParent: root._initialParent };
    }
    function restore(state) {
        root.start(state.id, state.original, state.parent, false);
        root._initialParent = state.initialParent;
        nameField.text = state.title;
        bodyField.text = state.body;
    }
    function start(id, title, parentId, focusField) {
        root._committed = false;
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
        parentField.currentIndex = Math.max(0, parentField.model.findIndex(p => p.id === parentId));
        root._initialParent = String(parentField.currentValue || "");
        if (focusField !== false) {
            root.focusTitle();
            nameField.selectAll();
        }
    }
    function focusTitle() { nameField.forceActiveFocus(); }
    function commit() {
        if (root._committed) return;
        const title = nameField.text.trim();
        if (!title) { nameField.forceActiveFocus(); return; }
        const parentId = parentField.currentValue || "";
        const pages = AppController.docPages;
        if (root.editing && pages.indexOfId(root.pageId) < 0) return;
        if (!root.editing && parentId && pages.indexOfId(parentId) < 0) return;
        const id = root.editing ? root.pageId : AppController.newDocPage(title, parentId);
        if (!id) return;
        if (root.editing && title !== root._originalTitle) AppController.renameDocPage(id, title);
        // A pre-existing page can be plain Markdown with no title heading.
        // Only rewrite the heading that was generated for this page.
        const content = root._editorBody === bodyField.text ? root._originalBody.slice(root._heading.length) : bodyField.text;
        const end = root._heading.slice(2 + root._originalTitle.length) || (content || !root.editing ? "\n\n" : "");
        const body = (!root.editing || root._heading ? "# " + title + end : "") + content;
        if (body !== AppController.docPageBody(id)) AppController.setDocPageBody(id, body);
        root._committed = true;
        root.committed(id);
    }
    Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
    Keys.onEscapePressed: root.cancelled()

    Text {
        Layout.fillWidth: true
        text: I18n.t(root.editing ? "docs.editPage" : "docs.newPage")
        textFormat: Text.PlainText
        color: Theme.text
        font.family: Theme.fontDisplay
        font.weight: Theme.fwHeading
        font.pixelSize: Theme.px(23)
    }
    QQC.TextField {
        id: nameField
        objectName: "docs-page-name"
        Layout.fillWidth: true
        QQC.ContextMenu.menu: TextEditMenu { editor: nameField }
        Accessible.name: placeholderText
        placeholderText: I18n.t("docs.pageName")
        color: Theme.text
        placeholderTextColor: Theme.textDim
        background: FieldFrame {}
        padding: Theme.spLg
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXl
        font.weight: Theme.fwHeading
        onAccepted: root.commit()
    }
    Text {
        visible: !root.editing
        text: I18n.t("docs.pageLocation")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    AppComboBox {
        id: parentField
        objectName: "docs-page-parent"
        visible: !root.editing
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Accessible.name: I18n.t("docs.pageLocation")
        textRole: "name"
        valueRole: "id"
        model: [{ id: "", name: I18n.t("docs.pageRoot") }].concat(root.pages)
    }
    QQC.ScrollView {
        id: draftScroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Theme.px(240)
        clip: true
        background: FieldFrame {}
        Item {
            width: draftScroll.availableWidth
            height: Math.max(draftScroll.availableHeight, bodyField.implicitHeight)
            QQC.TextArea {
                id: bodyField
                anchors.fill: parent
                selectByMouse: true
                objectName: "docs-page-content"
                QQC.ContextMenu.menu: TextEditMenu { editor: bodyField }
                placeholderText: I18n.t("docs.pageText")
                Accessible.name: placeholderText
                textFormat: TextEdit.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: TextEdit.Wrap
                color: Theme.text
                placeholderTextColor: Theme.textDim
                padding: Theme.spLg
                Keys.priority: Keys.BeforeItem
                Keys.onShortcutOverride: (e) => {
                    if (draftMdEditor.claimsShortcut(e.key, e.modifiers)) e.accepted = true;
                }
                Keys.onPressed: (e) => {
                    if (DesktopKeys.atEdge(bodyField, e)) return;
                    if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) {
                        e.accepted = true;
                        root.commit();
                        return;
                    }
                    draftMdEditor.setSelection(bodyField.selectionStart, bodyField.selectionEnd);
                    if (draftMdEditor.handleKey(e.key, e.modifiers)) e.accepted = true;
                }
            }
            MdLivePreview {
                editor: bodyField
                flickable: draftScroll.contentItem as Flickable
                rich: true
            }
        }
        MarkdownEditorController {
            id: draftMdEditor
            target: bodyField.textDocument
            cursorPosition: bodyField.cursorPosition
            selectionStart: bodyField.selectionStart
            selectionEnd: bodyField.selectionEnd
            onSelectionRequested: (start, end) => {
                if (start === end) bodyField.cursorPosition = start;
                else bodyField.select(start, end);
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        PillButton { objectName: "docs-page-cancel"; text: I18n.t("common.cancel"); onClicked: root.cancelled() }
        PillButton {
            objectName: "docs-page-save"
            text: I18n.t(root.editing ? "common.save" : "docs.createPage")
            enabled: nameField.text.trim().length > 0
            primary: true
            onClicked: root.commit()
        }
    }
}
