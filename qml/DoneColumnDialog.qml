// D with no column of the "Готово" stage (N/X-Err-Empty, R3-137): say so and
// offer the two ways out — make the column, or give an existing column that
// stage in Settings → Tasks. Esc leaves things as they are.
import QtQuick
import TodoCpp

SmallDialog {
    id: root
    objectName: "done-column-dialog"

    signal pickStageRequested()
    property string owner: ""
    readonly property string name: I18n.t("done.columnName")
    readonly property bool duplicate: (AppController.statuses || []).some(
        s => String(s.name).trim().toLowerCase() === root.name.trim().toLowerCase())

    title: I18n.t("done.noColumn.title")
    fact: I18n.t(root.duplicate ? "done.noColumn.exists" : "done.noColumn.fact")
    onAboutToShow: owner = AppController.activeProfileId
    onOpened: (root.duplicate ? pick : createColumn).forceActiveFocus(Qt.TabFocusReason)
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onStatusesChanged() { if (AppController.doneColumn()) root.close(); }
    }

    function create() {
        if (!root.opened || root.owner !== AppController.activeProfileId || root.duplicate || AppController.doneColumn()) return;
        AppController.addStatus(root.name, "", "done");
    }
    onAccepted: if (root.duplicate) pick.clicked(); else root.create()

    // Sheet order: the main button first.
    buttons: [
        PillButton {
            id: createColumn
            objectName: "done-column-create"
            visible: !root.duplicate
            primary: true
            // Filled only in bold; quiet draws it outlined (a-29, X-Err-Empty).
            solid: Style.fills
            text: I18n.t("done.noColumn.create")
            onClicked: root.create()
        },
        PillButton {
            id: pick
            objectName: "done-column-pick"
            primary: root.duplicate
            text: I18n.t("done.noColumn.pick")
            onClicked: { root.close(); root.pickStageRequested(); }
        }
    ]
}
