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
    preferredWidth: Theme.px(576)
    property bool reading: false
    readonly property bool applying: AppController.profileTransfer.applying
    readonly property bool canApply: !root.reading && !root.applying && !root.preview.error && !!root.preview.hash
    closePolicy: root.applying ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
    property string problem: ""

    property url fileUrl: ""
    property var preview: ({})
    // "new" | "merge"
    property string choice: "new"
    readonly property bool hasNamesake: !!root.preview.name && (AppController.profiles || []).some(p =>
        String(p.name || "").trim().toLowerCase() === String(root.preview.name).trim().toLowerCase())
    readonly property bool targetChanged: !!root.preview.activeId && (root.preview.activeId !== AppController.activeProfileId
        || !(AppController.profiles || []).some(p => p.id === root.preview.activeId && p.name === root.preview.activeName))
    readonly property string newLabel: I18n.t(root.hasNamesake ? "profileImport.newCopy" : "profileImport.asNew")
                                       .arg(root.preview.name || "Imported")
    readonly property string mergeLabel: I18n.t("profileImport.merge").arg(root.preview.activeName || "")
    readonly property bool canMerge: root.canApply && !root.preview.mergeConflict && !root.targetChanged
    readonly property bool storageBlocked: ["tooNew", "unreadable", "writeFailed"].includes(AppController.storageState)

    title: I18n.t("profileImport.title")
    fact: root.applying ? I18n.t("profileImport.applying")
          : root.reading ? I18n.t("profileImport.reading")
          : root.factText(root.preview)
    factColor: root.preview.error ? Theme.danger : Theme.textMuted

    function factText(p) {
        if (!p || p.error) return p && p.error ? String(p.error) : "";
        const source = [String(p.file || "")];
        if (p.version && !p.recoveryId) source.push(I18n.t("profileImport.version").arg(p.version));
        const parts = [source.filter(Boolean).join(" · ")];
        const records = [];
        if (p.tasks) records.push(I18n.count(p.tasks || 0, "profileImport.tasksN"));
        if (p.notes) records.push(I18n.count(p.notes || 0, "profileImport.notesN"));
        if (p.views) records.push(I18n.count(p.views || 0, "profileImport.viewsN"));
        for (const k of ["docs", "links", "snippets", "contacts", "people", "events", "attachments"]) {
            if (Number(p[k]) > 0) records.push(I18n.count(p[k], "profileImport." + k));
        }
        if (records.length) parts.push(records.join(" · "));
        if (Number(p.timers) > 0) parts.push(I18n.t("profileImport.timers").arg(p.timers));
        if (!records.length && !p.timers) parts.push(I18n.count(0, "profileImport.tasksN"));
        let message = parts.filter(Boolean).join("\n");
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

    function selectSource(id) {
        if (!root.canApply || !id || id === root.preview.recoveryId) return;
        root.problem = "";
        root.choice = "new";
        root.reading = true;
        if (!AppController.profileTransfer.selectRecoveryProfile(id)) {
            root.reading = false;
            root.preview = ({ error: I18n.t("profileImport.changed") });
            cancel.forceActiveFocus(Qt.TabFocusReason);
        }
    }

    function openFor(url) {
        if (root.applying || root.reading) return;
        root.problem = "";
        root.fileUrl = url;
        root.choice = "new";
        root.open();
        root.readFile();
    }

    function run() {
        if (!root.canApply || root.storageBlocked || root.targetChanged || !root.opened || (root.choice === "merge" && !root.canMerge)
                || (root.choice !== "merge" && root.choice !== "new")) return;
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
            if (root.canApply && sourceProfile.visible) sourceProfile.forceActiveFocus(Qt.TabFocusReason);
            else if (root.canApply) choices.forceActiveFocus(Qt.TabFocusReason);
            else cancel.forceActiveFocus(Qt.TabFocusReason);
        }
        function onFinished(error) {
            if (!root.visible) return;
            if (!error) {
                root.close();
                return;
            }
            if (root.preview.recoveryId) {
                root.preview = ({ error: error });
                cancel.forceActiveFocus(Qt.TabFocusReason);
                return;
            }
            root.problem = error;
            root.choice = "new";
            root.readFile();
        }
    }
    onAccepted: root.run()

    Text {
        objectName: "profile-import-problem"
        visible: root.canApply && (root.storageBlocked || root.targetChanged || root.problem.length > 0)
        Layout.fillWidth: true
        text: root.storageBlocked ? I18n.t("profileImport.storageBlocked")
              : root.targetChanged ? I18n.t("profileImport.targetChanged") : root.problem
        textFormat: Text.PlainText
        color: Theme.warning
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: sourceProfile.count > 1
        spacing: Theme.spXs
        Text {
            id: sourceLabel
            text: I18n.t("profileImport.recoverySource")
            font.pixelSize: Theme.fsSm
            color: Theme.textMuted
            Layout.fillWidth: true
            wrapMode: Text.Wrap
        }
        AppComboBox {
            id: sourceProfile
            objectName: "profile-import-source"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Accessible.name: sourceLabel.text
            enabled: root.canApply
            model: root.preview.recoveryProfiles || []
            textRole: "label"
            valueRole: "id"
            currentIndex: {
                const rows = sourceProfile.model || [];
                for (let i = 0; i < rows.length; i++) {
                    if (rows[i].id === root.preview.recoveryId) return i;
                }
                return -1;
            }
            onActivated: index => root.selectSource(valueAt(index))
        }
    }

    ColumnLayout {
        id: choices
        objectName: "profile-import-choices"
        Layout.fillWidth: true
        visible: root.canApply
        enabled: !root.targetChanged && !root.storageBlocked
        spacing: Theme.spXs
        focus: true
        activeFocusOnTab: true
        Accessible.role: Accessible.Grouping
        Accessible.name: root.title
        Keys.onUpPressed: root.choice = "new"
        Keys.onDownPressed: if (root.canMerge) root.choice = "merge"
        Keys.onPressed: event => {
            if (event.modifiers || (event.key !== Qt.Key_Home && event.key !== Qt.Key_End)) return;
            event.accepted = true;
            root.choice = event.key === Qt.Key_End && root.canMerge ? "merge" : "new";
        }
        Keys.onReturnPressed: (event) => { if (!event.isAutoRepeat) root.run(); }
        Keys.onEnterPressed: (event) => { if (!event.isAutoRepeat) root.run(); }
        Repeater {
            model: ["new", "merge"]
            delegate: Item {
                id: opt
                required property string modelData
                readonly property bool on: root.choice === opt.modelData
                readonly property string label: opt.modelData === "new" ? root.newLabel : root.mergeLabel
                objectName: "profile-import-" + opt.modelData
                enabled: opt.modelData === "new" || root.canMerge
                opacity: enabled ? 1 : 0.56
                Layout.fillWidth: true
                implicitHeight: Math.max(Theme.px(44), optText.implicitHeight + 2 * Theme.spMd)
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusMd
                    color: opt.on ? Theme.workFill : selectOption.hovered ? Theme.rowHighlight : "transparent"
                    border.color: opt.on ? Theme.workEdge : Theme.border
                }
                FocusRing { visible: opt.on && choices.activeFocus && AppController.keyboardNavigation }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spMd
                    anchors.rightMargin: Theme.spMd
                    spacing: Theme.spMd
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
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
                        Layout.alignment: Qt.AlignVCenter
                        textFormat: Text.PlainText
                        font.weight: opt.on ? Theme.fwHeading : Theme.fwBody
                        text: opt.label
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        wrapMode: Text.Wrap
                    }
                }
                ClickArea {
                    id: selectOption
                    label: opt.label
                    role: Accessible.RadioButton
                    checkable: true
                    checked: opt.on
                    activeFocusOnTab: false
                    onActivated: { root.choice = opt.modelData; choices.forceActiveFocus(Qt.OtherFocusReason); }
                }
            }
        }
        Text {
            objectName: "profile-import-consequence"
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            visible: !root.targetChanged && !root.storageBlocked
            text: root.choice === "new"
                ? I18n.t(root.hasNamesake ? "profileImport.numberedCopy" : "profileImport.keepProfiles")
                : root.preview.kept > 0 ? I18n.t("profileImport.kept").arg(root.preview.kept)
                : I18n.t("profileImport.mergeScope")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
        }
        Text {
            Layout.fillWidth: true
            visible: !!root.preview.recoveryId
            text: (root.preview.recoveryDrafts ? I18n.t("profileImport.recoveryDrafts").arg(root.preview.recoveryDrafts) + " " : "")
                  + I18n.t("profileImport.recoveryScope")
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
            small: root.width < Theme.px(400)
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            objectName: "profile-import-go"
            small: root.width < Theme.px(400)
            text: !root.canApply ? I18n.t("profileImport.go") : I18n.t(root.choice === "new"
                  ? "profile.createAndOpen" : "profileImport.mergeAction")
            actionHint: !root.canApply ? "" : root.choice === "new" ? root.newLabel : root.mergeLabel
            primary: true
            solid: Style.fills
            enabled: root.canApply && !root.storageBlocked && !root.targetChanged && (root.choice === "new" || root.canMerge)
            onClicked: root.run()
        }
    ]
}
