pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp

// "Импорт профиля (JSON)" (N/X-Dlg-Log-Import, R3-080): a preview first,
// nothing is written before the button. The fact line is the file, the build
// that wrote it and what it holds; two choices — a new profile, or merged into
// the active one, where an id that is already here is never overwritten.
// ↑ ↓ pick, Enter imports, Esc leaves nothing behind.
SmallDialog {
    id: root
    objectName: "profile-import-dialog"
    width: Theme.popupWidth(520, Overlay.overlay)
    property bool reading: false
    readonly property bool applying: AppController.profileTransfer.applying
    readonly property bool canApply: !root.reading && !root.applying && !root.preview.error && !!root.preview.hash
    closePolicy: root.applying ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
    property string problem: ""

    property url fileUrl: ""
    property var preview: ({})
    // "new" | "merge"
    property string choice: "new"
    readonly property bool canMerge: root.canApply && !root.preview.mergeConflict

    title: I18n.t("profileImport.title")
    fact: root.applying ? I18n.t("profileImport.applying")
          : root.reading ? I18n.t("profileImport.reading")
          : root.factText(root.preview) + (root.problem.length > 0 ? "\n" + root.problem : "")
    factColor: root.preview.error || root.problem.length > 0 ? Theme.danger : Theme.textDim

    function factText(p) {
        if (!p || p.error) return p && p.error ? String(p.error) : "";
        const parts = [String(p.file || "")];
        if (p.version) parts.push(I18n.t("profileImport.version").arg(p.version));
        parts.push([I18n.count(p.tasks || 0, "profileImport.tasksN"),
                    I18n.count(p.notes || 0, "profileImport.notesN"),
                    I18n.count(p.views || 0, "profileImport.viewsN")].join(", "));
        const extra = [];
        for (const k of ["docs", "links", "snippets", "contacts", "people", "events", "attachments", "timers"]) {
            if (Number(p[k]) > 0) extra.push(I18n.t("profileImport." + k).arg(p[k]));
        }
        if (extra.length) parts.push(extra.join(" · "));
        let message = parts.join(" · ");
        if (p.standalone) message += "\n" + I18n.t("profileImport.standalone").arg(p.standalone);
        if (p.mergeConflict) message += "\n" + I18n.t("profileImport.linkedConflict").arg(p.mergeConflict);
        return message;
    }

    function readFile() {
        root.preview = ({});
        root.reading = true;
        if (!AppController.profileTransfer.preview(root.fileUrl)) {
            root.reading = false;
            root.preview = ({ error: I18n.t("profileImport.busy") });
        }
    }

    function openFor(url) {
        if (root.applying) return;
        root.problem = "";
        root.fileUrl = url;
        root.choice = "new";
        root.open();
        root.readFile();
    }

    function run() {
        if (!root.canApply || !root.opened) return;
        if (!AppController.profileTransfer.apply(root.choice === "merge"))
            root.problem = I18n.t("profileImport.busy");
    }
    onClosed: {
        AppController.profileTransfer.dismiss();
        root.reading = false;
    }
    Connections {
        target: AppController.profileTransfer
        function onReviewed(summary) {
            if (!root.visible || !root.reading) return;
            if (summary.mergeConflict) root.choice = "new";
            root.preview = summary;
            root.reading = false;
            if (root.canApply) choices.forceActiveFocus(Qt.TabFocusReason);
            else cancel.forceActiveFocus(Qt.TabFocusReason);
        }
        function onFinished(error) {
            if (!root.visible) return;
            if (!error) {
                root.close();
                return;
            }
            root.problem = error;
            root.readFile();
        }
    }
    onAccepted: root.run()

    ColumnLayout {
        id: choices
        objectName: "profile-import-choices"
        Layout.fillWidth: true
        visible: root.canApply
        spacing: Theme.spXs
        focus: true
        Keys.onUpPressed: root.choice = "new"
        Keys.onDownPressed: if (root.canMerge) root.choice = "merge"
        Keys.onReturnPressed: (event) => { if (!event.isAutoRepeat) root.run(); }
        Keys.onEnterPressed: (event) => { if (!event.isAutoRepeat) root.run(); }
        Repeater {
            model: ["new", "merge"]
            delegate: Item {
                id: opt
                required property string modelData
                readonly property bool on: root.choice === opt.modelData
                readonly property string label: opt.modelData === "new"
                    ? I18n.t("profileImport.asNew").arg(root.preview.name || "")
                    : I18n.t("profileImport.merge").arg(root.preview.activeName || "")
                objectName: "profile-import-" + opt.modelData
                enabled: opt.modelData === "new" || root.canMerge
                opacity: enabled ? 1 : 0.56
                Layout.fillWidth: true
                implicitHeight: Math.max(Theme.chipH, optText.implicitHeight + Theme.spXs)
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.spMd
                    Rectangle {
                        Layout.alignment: Qt.AlignTop
                        Layout.topMargin: Theme.sp2xs
                        implicitWidth: Theme.px(14); implicitHeight: Theme.px(14)
                        radius: width / 2
                        color: "transparent"
                        // The same plain radio as the series question (R4-051).
                        border.width: opt.on ? 4 : 1.5
                        border.color: opt.on ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        id: optText
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        textFormat: Text.PlainText
                        text: opt.label
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        wrapMode: Text.Wrap
                    }
                }
                ClickArea {
                    label: opt.label
                    role: Accessible.RadioButton
                    checkable: true
                    checked: opt.on
                    onActivated: root.choice = opt.modelData
                }
            }
        }
        Text {
            Layout.fillWidth: true
            visible: root.choice === "merge" && root.preview.kept > 0
            text: I18n.t("profileImport.kept").arg(root.preview.kept || 0)
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
        }
        Text {
            Layout.fillWidth: true
            visible: root.preview.omitted > 0
            text: I18n.t("profileImport.omitted").arg(root.preview.omitted || 0)
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.warning
            font.pixelSize: Theme.fsSm
        }
    }

    buttons: [
        PillButton {
            id: cancel
            objectName: "profile-import-cancel"
            enabled: !root.applying
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            objectName: "profile-import-go"
            text: I18n.t("profileImport.go")
            primary: true
            solid: Style.fills
            enabled: root.canApply
            onClicked: root.run()
        }
    ]
}
