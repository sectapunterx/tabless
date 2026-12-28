// Names a saved view: "Save as view", "Rename", and "Edit view" with live
// query validation, inline field autocomplete, and live match count preview.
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
    readonly property alias text: nameField.text
    readonly property alias query: queryField.text
    readonly property var queryProblems: root.mode !== "rename" ? AppController.searchProblems(queryField.text) : []
    readonly property int matchCount: root.mode !== "rename" ? AppController.countMatchingTasks(queryField.text) : -1
    readonly property var _acFields: {
        if (root.mode === "rename") return [];
        const parts = String(queryField.text || "").split(/\s+/);
        const last = parts.length > 0 ? parts[parts.length - 1] : "";
        if (!last.length || last.indexOf(":") >= 0) return [];
        const bl = last.toLowerCase();
        return AppController.searchFields()
            .filter(f => f.toLowerCase().indexOf(bl) === 0)
            .slice(0, 6);
    }

    // Emitted with the trimmed name; the dialog closes itself. `query` holds
    // what the Query field says by then.
    signal named(string name)

    title: root.mode === "rename" ? I18n.t("savedview.dialog.renameTitle")
         : root.mode === "edit" ? I18n.t("savedview.dialog.editTitle") : I18n.t("savedview.dialog.saveTitle")
    fact: {
        if (root.slot < 1 || root.slot > 9) return I18n.t("savedview.dialog.factNoKey");
        const keys = [AppController.shortcutText("savedView." + root.slot),
                      AppController.shortcutText("savedView." + root.slot + ".alt")].filter(k => k.length > 0);
        if (keys.length === 0) return I18n.t("savedview.dialog.factNoKey");
        return keys.length === 1 ? I18n.t("savedview.dialog.fact").arg(keys[0])
                                 : I18n.t("savedview.dialog.fact2").arg(keys[0]).arg(keys[1]);
    }

    function _insertAcField(field) {
        const txt = String(queryField.text || "");
        const idx = txt.lastIndexOf(" ");
        queryField.text = (idx >= 0 ? txt.substring(0, idx + 1) : "") + field + ":";
    }
    function openFor(mode, name, query, slot) {
        root.mode = mode;
        root.slot = slot || 0;
        nameField.text = name || "";
        queryField.text = query || "";
        open();
        nameField.focusField();
    }

    function submit() {
        const name = nameField.text.trim();
        if (name.length === 0) return;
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
        onAccepted: root.submit()
    }
    DialogField {
        id: queryField
        fieldName: "saved-view-query-field"
        visible: root.mode !== "rename"
        label: I18n.t("savedview.dialog.query")
        mono: true
        onAccepted: root.submit()
    }
    Flow {
        visible: root.mode !== "rename" && root._acFields.length > 0
        Layout.fillWidth: true
        spacing: Theme.spXs
        Repeater {
            model: root._acFields
            delegate: PillButton {
                id: acBtn
                required property string modelData
                small: true
                text: acBtn.modelData + ":"
                onClicked: root._insertAcField(acBtn.modelData)
            }
        }
    }
    RowLayout {
        objectName: "saved-view-preview"
        visible: root.mode !== "rename"
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "saved-view-match-count"
            textFormat: Text.PlainText
            text: I18n.t("savedview.dialog.matchCount").arg(Math.max(0, root.matchCount))
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Item { Layout.fillWidth: true }
        Text {
            objectName: "saved-view-problems"
            visible: root.queryProblems.length > 0
            textFormat: Text.PlainText
            text: I18n.t("savedview.dialog.invalid").arg(root.queryProblems.join(", "))
            color: Theme.warning
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsXs
            elide: Text.ElideRight
            Layout.maximumWidth: Theme.px(260)
        }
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
