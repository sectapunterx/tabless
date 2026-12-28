pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// "Импорт папки Markdown" (R2-070, sheet X/N-Dlg-Log-Import): the folder
// (mono), what it holds — files, how many become notes, how many tasks the
// open checklists would make — what is skipped, the "- [ ] → tasks" choice,
// and "Другая папка" / "Импортировать". Nothing runs before the click; the
// picker hands over a folder whose contents it does not show.
QQC.Dialog {
    PopupArrival { popup: root }
    id: root
    objectName: "vault-import-confirm"

    property url folder
    property var summary: ({})
    property bool checklistTasks: false
    property string relocatedFrom: ""
    property string targetProfile: ""
    property string request: ""
    property bool reading: false
    property bool submitted: false
    property bool report: false

    // Emitted with the import's own summary once it has run.
    signal imported(var result)
    // "Другая папка": the owner opens the picker again.
    signal otherFolderRequested()

    function openFor(folderUrl) {
        root.report = false;
        root.folder = folderUrl;
        root.targetProfile = AppController.activeProfileId;
        root.relocatedFrom = "";
        root.checklistTasks = false;
        root.summary = ({});
        root.refresh();
        root.open();
    }
    function showReport(exported) {
        root.report = true;
        root.targetProfile = AppController.activeProfileId;
        root.relocatedFrom = "";
        root.submitted = false;
        root.reading = false;
        const warnings = Array.from(exported.skippedFiles || []).concat(
            Array.from(exported.missing || []).map(id => "attachments/" + id));
        root.summary = { folder: exported.folder, warnings: warnings };
        root.open();
    }
    function refresh() {
        root.reading = true;
        root.submitted = false;
        root.request = AppController.requestVaultPreview(root.folder, root.relocatedFrom);
    }
    function failed(message) {
        root.submitted = false;
        root.reading = false;
        root.summary = { folder: root.summary.folder, error: message };
        goBtn.forceActiveFocus(Qt.TabFocusReason);
    }
    function run() {
        if (root.report) { root.close(); return; }
        if (root.reading || root.submitted) return;
        if (root.targetProfile !== AppController.activeProfileId) { root.close(); return; }
        if (root.summary.error) {
            root.relocatedFrom = "";
            root.refresh();
            return;
        }
        if (!goBtn.enabled) return;
        root.submitted = true;
        root.reading = true;
        root.request = AppController.confirmVaultImport(root.request, root.checklistTasks && (root.summary.checklistItems || 0) > 0);
        if (!root.request) root.failed(I18n.t("notes.vault.reload"));
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.visible && root.targetProfile !== AppController.activeProfileId) root.close();
        }
        function onVaultRequestReady(id, result) { root.receive(id, result); }
    }
    function receive(id: string, result: var): void {
        if (id !== root.request) return;
        root.reading = false;
        if (result.error) {
            root.failed(result.error);
        } else if (root.submitted) {
            root.request = "";
            root.close();
            root.imported(result);
        } else {
            root.summary = result;
            if (goBtn.enabled) goBtn.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    onAboutToHide: {
        if (root.request) AppController.cancelVaultRequest(root.request);
        root.request = "";
        root.reading = false;
    }
    focus: true
    onOpened: if (!root.reading) (goBtn.enabled ? goBtn : otherFolder).forceActiveFocus(Qt.TabFocusReason)
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(Theme.px(560), (parent ? parent.width : Theme.px(560)) - 2 * Theme.sp2xl)
    padding: Theme.inset
    title: I18n.t(root.report ? "notes.vault.incomplete" : "notes.vault.previewTitle")

    header: DialogHeader { text: root.title }
    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Keys.onReturnPressed: root.run()
        Keys.onEnterPressed: root.run()
        Text {
            objectName: "vault-import-folder"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.summary.folder || ""
            maximumLineCount: 2
            elide: Text.ElideMiddle
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WrapAnywhere
        }
        Text {
            visible: (root.summary.previousSources || []).length > 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("notes.vault.sources")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        AppComboBox {
            objectName: "vault-import-source"
            enabled: !root.reading
            visible: (root.summary.previousSources || []).length > 0
            Layout.fillWidth: true
            model: {
                const rows = [I18n.t("notes.vault.independent")];
                for (const previous of root.summary.previousFolders || [])
                    rows.push(I18n.t("notes.vault.moved").arg(previous));
                return rows;
            }
            currentIndex: root.relocatedFrom === "" ? 0 : Array.from(root.summary.previousSources || []).indexOf(root.relocatedFrom) + 1
            onActivated: index => {
                root.relocatedFrom = index === 0 ? "" : root.summary.previousSources[index - 1];
                root.refresh();
            }
        }
        Text {
            visible: root.relocatedFrom !== ""
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.relocatedFrom ? (root.summary.previousFolders || [])[Array.from(root.summary.previousSources || []).indexOf(root.relocatedFrom)] || "" : ""
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WrapAnywhere
        }
        Text {
            objectName: "vault-import-summary"
            visible: !root.report
            Layout.topMargin: Theme.spSm
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: {
                if (root.reading) return I18n.t(root.submitted ? "notes.vault.applying" : "notes.vault.reading");
                const s = root.summary;
                if (s.error) return s.error;
                const parts = [I18n.count(s.files || 0, "notes.vault.files"),
                               I18n.count(s.imported || 0, "notes.vault.becomeNotes")];
                if ((s.updated || 0) > 0) parts.push(I18n.count(s.updated, "notes.vault.updatedN"));
                if ((s.unchanged || 0) + (s.kept || 0) > 0)
                    parts.push(I18n.count((s.unchanged || 0) + (s.kept || 0), "notes.vault.unchangedN"));
                if ((s.attachments || 0) > 0) parts.push(I18n.t("notes.vault.attachments").arg(s.attachments));
                if (root.checklistTasks && (s.checklistItems || 0) > 0)
                    parts.push(I18n.t("notes.vault.fromChecklists")
                               .arg(I18n.count(s.checklists, "notes.vault.checklists"))
                               .arg(I18n.count(s.checklistItems, "notes.vault.tasksN")));
                return parts.join(" · ");
            }
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Text {
            objectName: "vault-import-skipped"
            Layout.fillWidth: true
            visible: (root.summary.skipped || 0) > 0
            textFormat: Text.PlainText
            text: I18n.count(root.summary.skipped || 0, "notes.vault.skippedN")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Text {
            visible: (root.summary.conflicts || 0) > 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("notes.vault.previewConflicts")
            color: Theme.warning
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        ListView {
            id: warnings
            objectName: "vault-warning-list"
            model: root.summary.warnings || []
            visible: count > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(root.report ? 260 : 115), Math.max(Theme.px(42), contentHeight))
            clip: true
            activeFocusOnTab: true
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: ThinScrollBar {}
            delegate: SelectableText {
                required property string modelData
                width: warnings.width - Theme.spMd
                wrapMode: TextEdit.WrapAnywhere
                text: modelData
                textFormat: TextEdit.PlainText
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        Item {
            objectName: "vault-import-checklists"
            Layout.topMargin: Theme.spSm
            visible: (root.summary.checklistItems || 0) > 0
            implicitWidth: checkRow.implicitWidth
            implicitHeight: checkRow.implicitHeight
            RowLayout {
                id: checkRow
                spacing: Theme.spSm
                Rectangle {
                    implicitWidth: Theme.px(14); implicitHeight: Theme.px(14)
                    radius: Theme.radiusXs
                    color: root.checklistTasks ? Theme.text : "transparent"
                    border.width: 1
                    border.color: root.checklistTasks ? Theme.text : Theme.fieldBorder
                    Icon {
                        anchors.centerIn: parent
                        visible: root.checklistTasks
                        name: "check"
                        size: Theme.px(12)
                        color: Theme.bg
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("notes.vault.checklistTasks")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
            }
            ClickArea {
                objectName: "vault-import-checklists-toggle"
                enabled: !root.reading
                label: I18n.t("notes.vault.checklistTasks")
                onActivated: root.checklistTasks = !root.checklistTasks
            }
        }
    }

    footer: DialogFooter {
        PillButton {
            id: otherFolder
            objectName: "vault-import-other"
            visible: !root.report
            text: I18n.t(root.reading ? "common.cancel" : "notes.vault.otherFolder")
            onClicked: {
                const pick = !root.reading;
                root.close();
                if (pick) root.otherFolderRequested();
            }
        }
        PillButton {
            id: goBtn
            objectName: "vault-import-go"
            text: I18n.t(root.report ? "common.close" : root.summary.error ? "notes.vault.review" : "notes.vault.import")
            primary: true
            solid: Style.fills
            enabled: root.report || (!root.reading && !root.submitted && (!!root.summary.error || (root.summary.files || 0) > (root.summary.skipped || 0)))
            onClicked: root.run()
        }
    }
}
