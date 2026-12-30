// Name a view in one step. Show the filter in words until the user edits it.
import QtQuick
import QtQuick.Layouts
import TodoCpp

SmallDialog {
    id: root
    objectName: "saved-view-name-dialog"

    // "save" | "rename" | "edit" (name and query of a saved view)
    property string mode: "save"
    // The number the view will get in My views (0 = none, past 9).
    property int slot: 0
    property string summary: ""
    property string owner: ""
    property bool editingQuery: false
    property bool customName: false
    function suggest(text) {
        if (root.mode === "save" && !root.customName && root.visible)
            nameField.text = text;
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.visible && root.owner !== AppController.activeProfileId) root.close();
        }
    }
    readonly property alias text: nameField.text
    readonly property alias query: queryField.text

    // Emitted with the trimmed name; the dialog closes itself. `query` holds
    // what the Query field says by then.
    signal named(string name)

    title: root.mode === "rename" ? I18n.t("savedview.dialog.renameTitle")
         : root.mode === "edit" ? I18n.t("savedview.dialog.editTitle") : I18n.t("savedview.dialog.save")
    // The keys the view really gets (A6-24): Ctrl 6… for the first four and
    // g 1… for all nine, as bound now. Alt 1… are free since 0.8.
    fact: {
        if (root.mode !== "save") return "";
        const noKey = Workspace.sidebarBlock("views") ? I18n.t("savedview.dialog.factNoKey") : "";
        if (root.slot < 1 || root.slot > 9) return noKey;
        const keys = [I18n.shortcut("savedView." + root.slot),
                      I18n.shortcut("savedView." + root.slot + ".alt")].filter(k => k.length > 0);
        if (keys.length === 0) return noKey;
        return keys.length === 1 ? I18n.t("savedview.dialog.fact").arg(keys[0])
                                 : I18n.t("savedview.dialog.fact2").arg(keys[0]).arg(keys[1]);
    }

    function openFor(mode, name, query, slot) {
        root.owner = AppController.activeProfileId;
        root.editingQuery = mode === "edit";
        root.mode = mode;
        root.customName = false;
        root.slot = slot || 0;
        nameField.text = name || "";
        queryField.text = query || "";
        open();
        // Now, not on a later tick: a quick first keystroke would otherwise
        // land before the select-all and be replaced by it.
        if (root.editingQuery) queryField.focusField();
        else nameField.focusField();
    }

    function submit() {
        const name = nameField.text.trim();
        if (!root.visible || root.owner !== AppController.activeProfileId || name.length === 0) return;
        root.owner = "";
        root.close();
        root.named(name);
    }
    onAccepted: root.submit()

    DialogField {
        id: nameField
        fieldName: "saved-view-name-field"
        label: I18n.t("savedview.dialog.name")
        placeholderText: I18n.t("savedview.dialog.placeholder")
        maximumLength: 60
        input.onTextEdited: root.customName = true
        onAccepted: root.submit()
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        visible: root.mode !== "rename"
        Text {
            objectName: "saved-view-conditions"
            Layout.fillWidth: true
            visible: text.length > 0 && text !== root.text
            text: root.summary
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            objectName: "saved-view-edit-query"
            Layout.maximumWidth: parent.width
            small: true
            visible: !root.editingQuery
            text: I18n.t(root.query.length ? "query.editExpression" : "savedview.dialog.addQuery")
            onClicked: {
                root.editingQuery = true;
                queryField.focusField();
            }
        }
    }
    DialogField {
        id: queryField
        fieldName: "saved-view-query-field"
        visible: root.editingQuery
        label: I18n.t("savedview.dialog.query")
        mono: true
        onAccepted: root.submit()
    }

    buttons: [
        PillButton {
            objectName: "saved-view-cancel"
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            objectName: "saved-view-save"
            primary: true
            enabled: nameField.text.trim().length > 0
            text: I18n.t("editor.btn.save")
            onClicked: root.submit()
        }
    ]
}
