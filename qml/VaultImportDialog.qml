pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The folder picker cannot show its files. Review relative paths and the
// selected work here. A moved root is rebound as one folder.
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
    property var choices: ({})
    property bool clearOnReview: false
    readonly property bool moving: root.relocatedFrom.length > 0
    readonly property bool choosing: !root.report && !root.reading && !root.summary.error && (root.choices.total || 0) > 0
    readonly property int selectedCount: root.choices.selected || 0
    readonly property bool filtered: fileFilter.text.trim().length > 0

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
        root.clearOnReview = false;
        root.summary = ({});
        root.refresh();
        root.open();
    }
    function showReport(exported) {
        if (exported.profileId && exported.profileId !== AppController.activeProfileId) return;
        root.report = true;
        root.choices = ({});
        viewport.contentY = 0;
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
        root.checklistTasks = false;
        root.choices = ({});
        fileFilter.clear();
        viewport.contentY = 0;
        root.request = AppController.requestVaultPreview(root.folder, root.relocatedFrom);
        if (!root.request) root.failed(I18n.t("notes.vault.reload"));
    }
    function choose(op: string, path: string): void {
        if (!root.choosing) return;
        const result = AppController.vaultImportSelection(root.request, fileFilter.text, op, path);
        if (result.total === undefined) { root.failed(I18n.t("notes.vault.reload")); return; }
        // A new object also invalidates rows when two searches have identical counts.
        root.choices = Object.assign({}, result);
        if (!result.checklistItems) root.checklistTasks = false;
        if (op === "") {
            files.currentIndex = result.matches ? 0 : -1;
            files.positionViewAtBeginning();
        }
    }
    function fileAt(index: int): var {
        // Reading choices makes the visible delegates refresh even when two
        // successive filters find the same number of files.
        if (!root.choosing || index < 0 || index >= root.choices.matches) return ({});
        return AppController.vaultImportRow(root.request, index);
    }
    function toggleFile(index: int): void {
        if (root.moving) return;
        const row = root.fileAt(index);
        if (row.path) root.choose(row.checked ? "uncheck" : "check", row.path);
    }
    function focusFiles(): void {
        if (files.count > 0) {
            if (files.currentIndex < 0) files.currentIndex = 0;
            files.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    function focusPicker(): void {
        if (!root.visible || root.reading) return;
        if (root.choosing) fileFilter.forceActiveFocus(Qt.TabFocusReason);
        else (goBtn.enabled ? goBtn : otherFolder).forceActiveFocus(Qt.TabFocusReason);
    }
    function reveal(item: Item): void {
        const top = item.mapToItem(body, 0, 0).y;
        if (top < viewport.contentY) viewport.contentY = top;
        else if (top + item.height > viewport.contentY + viewport.height)
            viewport.contentY = Math.max(top, top + item.height - viewport.height);
    }
    function failed(message) {
        // A retry after a stale preview must never widen a partial selection.
        root.clearOnReview = root.clearOnReview || root.selectedCount < (root.choices.total || 0);
        root.choices = ({});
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
        root.request = AppController.confirmVaultImport(root.request, root.checklistTasks && (root.choices.checklistItems || 0) > 0);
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
            root.choices = result;
            if (root.clearOnReview && !root.moving) {
                root.choose("none", "");
                root.clearOnReview = false;
            }
            root.focusPicker();
        }
    }
    onAboutToHide: {
        root.choices = ({});
        if (root.request) AppController.cancelVaultRequest(root.request);
        root.request = "";
        root.reading = false;
    }
    onClosed: {
        root.summary = ({});
        root.folder = "";
        root.targetProfile = "";
        root.relocatedFrom = "";
        fileFilter.clear();
    }
    focus: true
    onOpened: root.focusPicker()
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(Theme.px(root.report ? 560 : 680), QQC.Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, QQC.Overlay.overlay)
    padding: Theme.inset
    title: I18n.t(root.report ? "notes.vault.incomplete" : "notes.vault.previewTitle")

    header: DialogHeader {
        text: root.title
        rightPadding: Theme.inset + closeReview.width + Theme.spSm
        IconButton {
            id: closeReview
            objectName: "vault-import-close"
            visible: !root.report && !root.reading
            anchors.right: parent.right
            anchors.rightMargin: Theme.inset
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Theme.inset / 2
            width: Theme.px(24)
            height: width
            glyph: "×"
            label: I18n.t("common.cancel")
            onActivated: root.reject()
        }
    }
    background: ModalSurface {}

    contentItem: Flickable {
        id: viewport
        clip: true
        implicitHeight: body.implicitHeight
        contentWidth: width
        contentHeight: body.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        QQC.ScrollBar.vertical: ThinScrollBar {}
        Keys.onShortcutOverride: event => {
            if (root.choosing && (event.matches(StandardKey.Find)
                    || (event.key === Qt.Key_Escape && fileFilter.text.length && !fileFilter.inputMethodComposing)))
                event.accepted = true;
        }
        Keys.onPressed: event => {
            if (root.choosing && event.matches(StandardKey.Find)) {
                fileFilter.forceActiveFocus(Qt.ShortcutFocusReason);
                fileFilter.selectAll();
                event.accepted = true;
            } else if (root.choosing && event.key === Qt.Key_Escape && fileFilter.text.length && !fileFilter.inputMethodComposing) {
                fileFilter.clear();
                fileFilter.forceActiveFocus(Qt.TabFocusReason);
                event.accepted = true;
            }
        }
        ColumnLayout {
            id: body
            width: Math.max(0, viewport.width - Theme.spSm)
            spacing: Theme.spSm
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
                    root.clearOnReview = root.clearOnReview || root.selectedCount < (root.choices.total || 0);
                    root.relocatedFrom = index === 0 ? "" : root.summary.previousSources[index - 1];
                    root.refresh();
                }
            }
            Text {
                visible: root.relocatedFrom !== ""
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.moving ? I18n.t("notes.vault.wholeMove")
                    .arg((root.summary.previousFolders || [])[Array.from(root.summary.previousSources || []).indexOf(root.relocatedFrom)] || "") : ""
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                wrapMode: Text.WrapAnywhere
            }
            RowLayout {
                visible: root.choosing
                Layout.fillWidth: true
                spacing: Theme.spSm
                DesktopField {
                    id: fileFilter
                    objectName: "vault-import-search"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: I18n.t("notes.vault.filter")
                    Accessible.name: placeholderText
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    font.pixelSize: Theme.fsMd
                    background: FieldFrame {}
                    selectByMouse: true
                    leftPadding: vaultFilterIcon.width + 2 * Theme.spMd
                    Icon {
                        id: vaultFilterIcon
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spMd
                        anchors.verticalCenter: parent.verticalCenter
                        name: "search"
                        color: Theme.textMuted
                        size: Theme.fsMd
                    }
                    rightPadding: clearSearch.visible ? clearSearch.width + Theme.spSm : Theme.spSm
                    onTextChanged: if (root.choosing) root.choose("", "")
                    onAccepted: root.focusFiles()
                    onActiveFocusChanged: if (activeFocus) root.reveal(fileFilter)
                    Keys.onEscapePressed: event => {
                        if (text.length && !inputMethodComposing) fileFilter.clear();
                        else event.accepted = false;
                    }
                    Keys.onShortcutOverride: event => {
                        if (event.key === Qt.Key_Escape && text.length && !inputMethodComposing) event.accepted = true;
                    }
                    Keys.onDownPressed: event => {
                        if (inputMethodComposing) { event.accepted = false; return; }
                        root.focusFiles();
                    }
                    IconButton {
                        id: clearSearch
                        visible: fileFilter.text.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.sp2xs
                        glyph: "×"
                        label: I18n.t("settings.search.clear")
                        onActivated: { fileFilter.clear(); fileFilter.forceActiveFocus(); }
                    }
                }
                Text {
                    visible: root.filtered
                    textFormat: Text.PlainText
                    text: I18n.t("notes.vault.matches").arg(root.choices.matches || 0)
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            Flow {
                visible: root.choosing && !root.moving
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.spXs
                PillButton {
                    objectName: "vault-import-all"
                    small: true
                    text: I18n.t("notes.vault.selectAll")
                    enabled: root.selectedCount < (root.choices.total || 0)
                    onClicked: root.choose("all", "")
                }
                PillButton {
                    objectName: "vault-import-none"
                    small: true
                    text: I18n.t("notes.vault.selectNone")
                    enabled: root.selectedCount > 0
                    onClicked: root.choose("none", "")
                }
                PillButton {
                    objectName: "vault-import-only"
                    visible: root.filtered
                    small: true
                    text: I18n.t("notes.vault.onlyMatches")
                    enabled: (root.choices.matches || 0) > 0 && (root.selectedCount !== root.choices.matches
                             || root.choices.checkedMatches !== root.choices.matches)
                    onClicked: root.choose("only", "")
                }
                PillButton {
                    objectName: "vault-import-group"
                    readonly property bool removeGroup: root.choices.checkedMatches === root.choices.matches
                    visible: root.filtered
                    small: true
                    text: I18n.t(removeGroup ? "notes.vault.removeMatches" : "notes.vault.addMatches")
                    enabled: (root.choices.matches || 0) > 0
                    onClicked: root.choose(removeGroup ? "remove" : "add", "")
                }
            }
            Rectangle {
                visible: root.choosing
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(root.choices.total || 0, Math.max(3, Math.min(7,
                     Math.floor((root.parent ? root.parent.height : 700) * 0.30 / files.rowHeight)))) * files.rowHeight + 2
                color: Theme.panel
                border.color: Theme.fieldBorder
                radius: Theme.radiusSm
                Text {
                    anchors.centerIn: parent
                    visible: files.count === 0
                    text: I18n.t("notes.vault.noMatches")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                ListView {
                    id: files
                    objectName: "vault-import-files"
                    readonly property int rowHeight: Math.max(Theme.px(30), Theme.fsSm + Theme.spLg)
                    anchors.fill: parent
                    anchors.margins: 1
                    clip: true
                    model: root.choosing ? root.choices.matches || 0 : 0
                    activeFocusOnTab: count > 0
                    keyNavigationEnabled: true
                    onActiveFocusChanged: if (activeFocus) root.reveal(files)
                    boundsBehavior: Flickable.StopAtBounds
                    QQC.ScrollBar.vertical: ThinScrollBar {}
                    Accessible.role: Accessible.List
                    Accessible.name: I18n.t("notes.vault.selected").arg(root.selectedCount).arg(root.choices.total || 0)
                    Keys.onSpacePressed: event => { if (!event.isAutoRepeat) root.toggleFile(currentIndex); }
                    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.toggleFile(currentIndex); }
                    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.toggleFile(currentIndex); }
                    Keys.onShortcutOverride: event => {
                        if (!root.moving && event.matches(StandardKey.SelectAll)) event.accepted = true;
                    }
                    Keys.onPressed: event => {
                        if (files.count === 0) return;
                        if (!root.moving && event.matches(StandardKey.SelectAll)) {
                            if (!event.isAutoRepeat) root.choose(root.filtered ? "add" : "all", "");
                            event.accepted = true;
                            return;
                        }
                        const page = Math.max(1, Math.floor(files.height / files.rowHeight));
                        switch (event.key) {
                        case Qt.Key_Home: files.currentIndex = 0; break;
                        case Qt.Key_End: files.currentIndex = files.count - 1; break;
                        case Qt.Key_PageDown: files.currentIndex = Math.min(files.count - 1, files.currentIndex + page); break;
                        case Qt.Key_PageUp: files.currentIndex = Math.max(0, files.currentIndex - page); break;
                        default: return;
                        }
                        event.accepted = true;
                    }
                    delegate: Rectangle {
                        id: fileRow
                        required property int index
                        readonly property var entry: root.fileAt(index)
                        readonly property bool current: files.activeFocus && index === files.currentIndex
                        width: files.width - Theme.spMd
                        height: files.rowHeight
                        radius: Theme.radiusSm
                        color: current ? Theme.workFill : hit.hovered ? Theme.rowHighlight : "transparent"
                        border.color: current ? Theme.focusRing : "transparent"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spSm
                            anchors.rightMargin: Theme.spSm
                            spacing: Theme.spSm
                            Rectangle {
                                visible: !root.moving
                                implicitWidth: Theme.px(14)
                                implicitHeight: implicitWidth
                                radius: Theme.radiusXs
                                color: fileRow.entry.checked ? Theme.accent : "transparent"
                                border.color: fileRow.entry.checked ? Theme.accent : Theme.fieldBorder
                                Icon {
                                    anchors.centerIn: parent
                                    visible: !!fileRow.entry.checked
                                    name: "check"
                                    size: Theme.px(12)
                                    color: Theme.textOnAccent
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                textFormat: Text.PlainText
                                text: fileRow.entry.path || ""
                                elide: Text.ElideMiddle
                                QQC.ToolTip.visible: truncated && (hit.hovered || fileRow.current)
                                QQC.ToolTip.delay: 450
                                QQC.ToolTip.text: text
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                id: status
                                Layout.maximumWidth: Math.max(Theme.spLg, fileRow.width * 0.43)
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: I18n.t(fileRow.entry.action === "create" ? "notes.vault.newFile"
                                    : fileRow.entry.action === "update" ? "notes.vault.updateFile"
                                    : fileRow.entry.action === "conflict" ? "notes.vault.conflictFile"
                                    : fileRow.entry.action === "keep" ? "notes.vault.keepFile" : "notes.vault.sameFile")
                                color: fileRow.entry.action === "conflict" ? Theme.warning : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                        }
                        ClickArea {
                            id: hit
                            activeFocusOnTab: false
                            role: root.moving ? Accessible.ListItem : Accessible.CheckBox
                            checkable: !root.moving
                            checked: !!fileRow.entry.checked
                            label: (fileRow.entry.path || "") + " · " + status.text
                            cursorShape: root.moving ? Qt.ArrowCursor : Qt.PointingHandCursor
                            onActivated: {
                                files.currentIndex = fileRow.index;
                                files.forceActiveFocus(Qt.MouseFocusReason);
                                root.toggleFile(fileRow.index);
                            }
                        }
                    }
                }
            }
            Text {
                objectName: "vault-import-summary"
                visible: !root.report
                Layout.topMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: {
                    if (root.reading) return I18n.t(root.submitted ? "notes.vault.applying" : "notes.vault.reading");
                    if (root.summary.error) return root.summary.error;
                    const s = root.choices;
                    if (!s.total) return I18n.count(0, "notes.vault.files");
                    const parts = [I18n.t("notes.vault.selected").arg(root.selectedCount).arg(s.total)];
                    const hidden = root.selectedCount - (s.checkedMatches || 0);
                    if (root.filtered && hidden > 0) parts.push(I18n.t("notes.vault.outsideFilter").arg(hidden));
                    parts.push(I18n.count(s.imported || 0, "notes.vault.becomeNotes"));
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
                visible: (root.choices.conflicts || 0) > 0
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
                model: (root.report ? root.summary.warnings : root.choices.warnings) || []
                visible: count > 0
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(Theme.px(root.report ? 260 : 115), Math.max(Theme.px(42), contentHeight))
                clip: true
                activeFocusOnTab: true
                onActiveFocusChanged: if (activeFocus) root.reveal(warnings)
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
                id: checklistToggle
                objectName: "vault-import-checklists"
                Layout.topMargin: Theme.spSm
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: (root.choices.checklistItems || 0) > 0
                implicitWidth: checkRow.implicitWidth
                implicitHeight: checkRow.implicitHeight
                RowLayout {
                    id: checkRow
                    width: parent.width
                    spacing: Theme.spSm
                    Rectangle {
                        implicitWidth: Theme.px(14); implicitHeight: Theme.px(14)
                        radius: Theme.radiusXs
                        color: root.checklistTasks ? Theme.accent : "transparent"
                        border.width: 1
                        border.color: root.checklistTasks ? Theme.accent : Theme.fieldBorder
                        Icon {
                            anchors.centerIn: parent
                            visible: root.checklistTasks
                            name: "check"
                            size: Theme.px(12)
                            color: Theme.textOnAccent
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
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
                    role: Accessible.CheckBox
                    checkable: true
                    checked: root.checklistTasks
                    onActiveFocusChanged: if (activeFocus) root.reveal(checklistToggle)
                    label: I18n.t("notes.vault.checklistTasks")
                    onActivated: root.checklistTasks = !root.checklistTasks
                }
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
            text: root.report ? I18n.t("common.close")
                : root.summary.error ? I18n.t("notes.vault.review")
                : !root.choosing ? I18n.t("notes.vault.import")
                : I18n.t(root.moving ? "notes.vault.moveCount" : "notes.vault.importCount").arg(root.selectedCount)
            primary: true
            solid: Style.fills
            enabled: root.report || (!root.reading && !root.submitted && (!!root.summary.error || root.selectedCount > 0))
            onClicked: root.run()
        }
    }
}
