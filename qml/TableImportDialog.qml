pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Notes → Импорт → a table into a note (dogfood 2026-10-23 #9, Import.dc.html
// and ImportTxt.dc.html). A workbook shows its sheets; any other text has its
// separator found — Tab, ";", ",", "|", two spaces or more — or chosen, the
// preview following at once. Lines without it are left out and counted.
// Every row goes in as one table, however many (the owner's call). Text with
// no table can still go in as it is.
QQC.Dialog {
    PopupArrival { popup: root }
    id: root
    objectName: "table-import"

    // A frozen copy of the exact source the user previewed.
    property var source: null
    property string request: ""
    property bool refreshQueued: false
    property int skippedPage: 0
    property bool keepOriginal: false
    property string receiver: ""
    property bool sameDocument: true
    function checkReceiver() {
        if (!root.intoCurrent || (root.canInsert && root.receiver === AppController.activeNoteId && root.sameDocument)) return true;
        root.intoCurrent = false;
        root.canInsert = false;
        root.submitted = false;
        AppController.showToast(I18n.t("att.import.changed"));
        return false;
    }
    readonly property bool loading: root.request.length > 0
    // The note is open and editable: "into the current note" is offered.
    property bool canInsert: false
    property string separator: "auto"
    property string custom: ""
    property bool firstRowHeader: true
    property bool skipLinesWithout: true
    property bool collapse: false
    property int sheet: 0
    property bool intoCurrent: false
    property bool showSkipped: false
    property var preview: ({})

    readonly property bool isText: root.preview.kind === "text"
    readonly property bool isTable: root.preview.isTable === true
    readonly property string baseName: {
        const n = String(root.preview.name || "");
        const dot = n.lastIndexOf(".");
        return n.length === 0 ? I18n.t("tableImport.clipboardName") : dot > 0 ? n.substring(0, dot) : n;
    }

    // markdown: the table (or the text); title: a new note's.
    signal imported(string markdown, bool intoCurrent, string title)

    function options() {
        return {
            separator: root.separator, custom: root.custom, header: root.firstRowHeader,
            skipLinesWithout: root.skipLinesWithout, collapse: root.collapse, sheet: root.sheet
        };
    }
    function refresh() {
        if (root.source === null || root.submitted) return;
        if (root.loading) {
            root.refreshQueued = true;
            return;
        }
        root.refreshQueued = false;
        root.skippedPage = 0;
        root.receive(AppController.processTableImport(root.source, root.options(), false));
    }
    function receive(result: var): void {
        root.request = String(result.request || "");
        if (root.loading) return;
        if (root.submitted) {
            if (!root.checkReceiver()) return;
            if (!result.markdown) {
                root.submitted = false;
                if (result.error) AppController.showToast(result.error);
                return;
            }
            const title = root.baseName;
            const insert = root.intoCurrent && root.canInsert;
            root.close();
            root.imported(result.markdown, insert, title);
            return;
        }
        root.source = result.snapshot ?? null;
        if (root.refreshQueued && root.source) {
            root.refresh();
            return;
        }
        root.preview = result;
        if (root.isTable && cancelTable.activeFocus) importTable.forceActiveFocus(Qt.TabFocusReason);
    }
    Connections {
        target: AppController
        function onTableImportReady(token: string, result: var) {
            if (token === root.request) root.receive(result);
        }
        function onActiveProfileChanged() {
            if (root.visible) root.close();
        }
        function onActiveNoteChanged() {
            if (root.visible && root.receiver !== AppController.activeNoteId) {
                if (root.loading && root.submitted && root.intoCurrent) {
                    root.request = "";
                    root.close();
                    AppController.showToast(I18n.t("att.import.changed"));
                    return;
                }
                root.intoCurrent = false;
                root.canInsert = false;
            }
        }
    }
    onAboutToHide: root.request = ""
    onClosed: {
        root.request = "";
        root.source = null;
        root.preview = ({});
    }
    function openFor(src, insertable) {
        root.request = "";
        root.source = null;
        root.preview = ({});
        root.keepOriginal = false;
        root.submitted = false;
        root.refreshQueued = false;
        root.receiver = AppController.activeNoteId;
        root.canInsert = insertable;
        root.intoCurrent = false;
        root.separator = "auto";
        root.custom = "";
        root.firstRowHeader = !/\.log$/i.test(String(src));
        root.skipLinesWithout = true;
        root.collapse = false;
        root.sheet = 0;
        root.showSkipped = false;
        root.source = src;
        root.refresh();
        root.open();
    }
    function run(asText, fileOnly) {
        if (root.submitted || root.loading || root.source === null || (!asText && !fileOnly && !root.isTable)) return;
        if (!root.checkReceiver()) return;
        const o = root.options();
        o.keepOriginal = root.keepOriginal && !asText;
        o.asText = asText === true;
        o.fileOnly = fileOnly === true;
        root.submitted = true;
        root.receive(AppController.processTableImport(root.source, o, true));
    }

    onSeparatorChanged: if (root.visible) root.refresh()
    onCustomChanged: if (root.visible) root.refresh()
    onFirstRowHeaderChanged: if (root.visible) root.refresh()
    onSkipLinesWithoutChanged: if (root.visible) root.refresh()
    onCollapseChanged: if (root.visible) root.refresh()
    onSheetChanged: if (root.visible) root.refresh()

    property bool submitted: false
    onAboutToShow: root.submitted = false
    focus: true
    onOpened: (importTable.enabled ? importTable : cancelTable).forceActiveFocus(Qt.TabFocusReason)
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(Theme.px(740), parent)
    height: Math.min(implicitHeight, Math.max(1, (parent ? parent.height : Theme.px(700)) - 2 * Theme.spLg))
    padding: Theme.inset
    title: I18n.t("tableImport.title")

    header: DialogHeader { text: root.title }
    background: ModalSurface {}

    component Check: Item {
        id: check
        property string text: ""
        property bool checked: false
        signal toggled()
        implicitWidth: Math.min(Math.max(1, scrolling.availableWidth), checkRow.implicitWidth)
        implicitHeight: checkRow.implicitHeight
        RowLayout {
            id: checkRow
            width: check.width
            spacing: Theme.spSm
            Rectangle {
                implicitWidth: Theme.px(14); implicitHeight: Theme.px(14)
                radius: Theme.radiusXs
                color: check.checked ? Theme.accent : "transparent"
                border.width: 1
                border.color: check.checked ? Theme.accent : Theme.fieldBorder
                Icon {
                    anchors.centerIn: parent
                    visible: check.checked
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
                text: check.text
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
        }
        ClickArea {
            role: Accessible.CheckBox
            checkable: true
            checked: check.checked
            label: check.text
            onActivated: check.toggled()
        }
    }

    component Chip: Rectangle {
        id: chip
        property string text: ""
        property bool on: false
        signal picked()
        implicitWidth: Math.min(Math.max(1, scrolling.availableWidth), chipText.implicitWidth + 2 * Theme.spMd)
        implicitHeight: chipText.implicitHeight + 2 * Theme.spXs
        radius: Theme.radiusMd
        color: chip.on ? Theme.workFill : "transparent"
        border.width: 1
        border.color: chip.on ? Theme.workEdge : Theme.border
        Text {
            id: chipText
            anchors.centerIn: parent
            width: Math.max(1, chip.width - 2 * Theme.spMd)
            elide: Text.ElideMiddle
            textFormat: Text.PlainText
            text: chip.text
            color: chip.on ? Theme.textStrong : Theme.textMuted
            font.weight: chip.on ? Theme.fwTitle : Theme.fwBody
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        ClickArea {
            role: Accessible.RadioButton
            checkable: true
            checked: chip.on
            label: chip.text
            onActivated: chip.picked()
        }
    }

    contentItem: QQC.ScrollView {
        id: scrolling
        clip: true
        contentWidth: availableWidth
        contentHeight: fields.implicitHeight
        QQC.ScrollBar.vertical: ThinScrollBar {}
        ColumnLayout {
            id: fields
            enabled: !root.submitted
            width: scrolling.availableWidth
            spacing: Theme.spMd
            Keys.onReturnPressed: root.run(false, false)
            Keys.onEnterPressed: root.run(false, false)

            // "l2_sched_trace.txt · 1 284 строки"
            Text {
                objectName: "table-import-source"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.loading ? I18n.t("tableImport.loading") : [root.preview.name || I18n.t("tableImport.clipboardName"),
                       root.isText ? I18n.count(root.preview.lines || 0, "tableImport.linesN") : ""]
                      .filter((s) => s.length > 0).join(" · ")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                elide: Text.ElideMiddle
            }
            Text {
                visible: String(root.preview.error || "").length > 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.preview.error || ""
                color: Theme.danger
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }

            // A workbook's sheets.
            Flow {
                visible: !root.isText && (root.preview.sheets || []).length > 1
                Layout.fillWidth: true
                spacing: Theme.spXs
                Repeater {
                    model: root.preview.sheets || []
                    delegate: Chip {
                        required property var modelData
                        required property int index
                        objectName: "table-import-sheet-" + index
                        text: String(modelData)
                        on: root.sheet === index
                        onPicked: root.sheet = index
                    }
                }
            }

            // The separator: found, or chosen.
            ColumnLayout {
                visible: root.isText
                Layout.fillWidth: true
                spacing: Theme.spXs
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("tableImport.separator")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    Repeater {
                        model: ["auto", "tab", "semicolon", "comma", "pipe", "spaces", "custom"]
                        delegate: Chip {
                            required property string modelData
                            objectName: "table-import-sep-" + modelData
                            text: modelData === "auto"
                                  ? (root.separator === "auto" && root.isTable
                              ? I18n.t("tableImport.sep.auto").arg(I18n.t("tableImport.sepShort." + root.preview.separator))
                              : I18n.t("tableImport.sepShort.auto"))
                                  : I18n.t("tableImport.sep." + modelData)
                            on: root.separator === modelData
                            onPicked: root.separator = modelData
                        }
                    }
                    DesktopField {
                        objectName: "table-import-custom"
                    Accessible.name: I18n.t("tableImport.sepShort.custom")
                        visible: root.separator === "custom"
                        width: Theme.px(48)
                        maximumLength: 1
                        text: root.custom
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsSm
                        background: FieldFrame {}
                        onTextEdited: root.custom = text
                    }
                }
                // "Нашёл «|» — 5 колонок в 1 241 из 1 284 строк"
                Text {
                    objectName: "table-import-found"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.isTable
                          ? I18n.t("tableImport.found")
                                .arg(I18n.t("tableImport.sepShort." + (root.preview.separator || "tab")))
                                .arg(root.preview.columns || 0)
                                .arg(root.preview.matched || 0)
                                .arg(root.preview.lines || 0)
                          : I18n.t("tableImport.noTable")
                    color: root.isTable ? Theme.textMuted : Theme.warning
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.Wrap
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: Theme.spLg
                Check {
                    objectName: "table-import-header"
                    text: I18n.t("tableImport.header")
                    checked: root.firstRowHeader
                    onToggled: root.firstRowHeader = !root.firstRowHeader
                }
                Check {
                    visible: root.isText
                    objectName: "table-import-skip"
                    text: I18n.t("tableImport.skipWithout")
                    checked: root.skipLinesWithout
                    onToggled: root.skipLinesWithout = !root.skipLinesWithout
                }
                Check {
                    visible: root.isText
                    objectName: "table-import-collapse"
                    text: I18n.t("tableImport.collapse")
                    checked: root.collapse
                    onToggled: root.collapse = !root.collapse
                }
            }

            // The first rows, as they will go in.
            Rectangle {
                objectName: "table-import-preview"
                visible: root.isTable
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(previewCol.implicitHeight, Theme.px(240)) + 2
                radius: Theme.radiusMd
                color: Theme.bg
                border.width: 1
                border.color: Theme.border
                clip: true
                Flickable {
                    id: tableViewport
                    objectName: "table-import-viewport"
                    anchors.fill: parent
                    anchors.margins: 1
                    contentWidth: Math.max(width, previewCol.implicitWidth)
                    contentHeight: previewCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    QQC.ScrollBar.vertical: ThinScrollBar {}
                    QQC.ScrollBar.horizontal: ThinScrollBar {}
                    Column {
                        id: previewCol
                        readonly property int columns: Math.max(1, (root.preview.rows || [])[0]?.length || 0)
                        readonly property int cellWidth: Math.max(Theme.px(128), Math.floor(tableViewport.width / columns))
                        Repeater {
                            model: (root.preview.rows || []).slice(0, 51)
                            delegate: Row {
                                id: prow
                                required property var modelData
                                required property int index
                                Repeater {
                                    model: prow.modelData
                                    delegate: Text {
                                        required property var modelData
                                        width: previewCol.cellWidth
                                        leftPadding: Theme.spMd
                                        rightPadding: Theme.spMd
                                        topPadding: Theme.spXs
                                        bottomPadding: Theme.spXs
                                        textFormat: Text.PlainText
                                        text: String(modelData)
                                        elide: Text.ElideRight
                                        color: prow.index === 0 ? Theme.textStrong : Theme.text
                                        font.family: prow.index === 0 ? Theme.fontUi : Theme.fontMono
                                        font.pixelSize: Theme.fsSm
                                        font.weight: prow.index === 0 ? Theme.fwTitle : Theme.fwBody
                                        Rectangle {
                                            anchors.fill: parent
                                            z: -1
                                            color: prow.index === 0 ? Theme.panel2 : "transparent"
                                            border.color: Theme.withAlpha(Theme.border, 0.6)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            // "…ещё 1 238 строк одной таблицей · 43 строки пропущены · показать"
            RowLayout {
                visible: root.isTable
                Layout.fillWidth: true
                spacing: Theme.spXs
                Text {
                    objectName: "table-import-rest"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: {
                        const parts = [I18n.count(root.preview.total || 0, "tableImport.rowsOneTable")];
                        if (root.preview.columnsShown < root.preview.columns)
                            parts.push(I18n.t("tableImport.columnsShown").arg(root.preview.columnsShown).arg(root.preview.columns));
                        if ((root.preview.skipped || 0) > 0)
                            parts.push(I18n.count(root.preview.skipped, "tableImport.skippedN"));
                        return parts.join(" · ");
                    }
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.Wrap
                }
                Text {
                    id: showSkippedLink
                    visible: (root.preview.skipped || 0) > 0
                    textFormat: Text.PlainText
                    text: root.showSkipped ? I18n.t("tableImport.hideSkipped") : I18n.t("tableImport.showSkipped")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.underline: true
                    ClickArea {
                        objectName: "table-import-show-skipped"
                        anchors.margins: -Theme.sp2xs
                        label: showSkippedLink.text
                        onActivated: root.showSkipped = !root.showSkipped
                    }
                }
            }
            RowLayout {
                visible: root.showSkipped && (root.preview.skippedPages || 0) > 1
                Layout.fillWidth: true
                PillButton {
                    objectName: "table-import-skip-prev"
                    text: "←"
                    Accessible.name: I18n.t("viewer.prevPage")
                    enabled: root.skippedPage > 0
                    onClicked: root.skippedPage -= 1
                }
                Text {
                    text: (root.skippedPage + 1) + " / " + (root.preview.skippedPages || 1)
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                }
                PillButton {
                    objectName: "table-import-skip-next"
                    text: "→"
                    Accessible.name: I18n.t("viewer.nextPage")
                    enabled: root.skippedPage + 1 < (root.preview.skippedPages || 0)
                    onClicked: root.skippedPage += 1
                }
            }
            QQC.ScrollView {
                id: skippedScroll
                visible: root.showSkipped && (root.preview.skipped || 0) > 0
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(skippedText.implicitHeight, Theme.px(120))
                Text {
                    id: skippedText
                    objectName: "table-import-skipped"
                    textFormat: Text.PlainText
                    text: root.showSkipped && root.source && !root.loading
                        ? AppController.skippedTableLines(root.source, root.skippedPage).join("\n") : ""
                    onTextChanged: {
                        const flick = skippedScroll.contentItem as Flickable;
                        if (flick) { flick.contentX = 0; flick.contentY = 0; }
                    }
                    color: Theme.textDim
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                }
            }

            Text {
                objectName: "table-import-changed"
                visible: (root.preview.multiline || 0) > 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: visible ? I18n.t("tableImport.changed").arg(root.preview.multiline)
                                .arg(root.preview.exampleRow).arg(root.preview.exampleColumn)
                                .arg(root.preview.example || "∅") : ""
                color: Theme.warning
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            Check {
                objectName: "table-import-keep-original"
                visible: root.isTable && !!root.preview.canAttach
                text: I18n.t("tableImport.keepOriginal")
                checked: root.keepOriginal
                onToggled: root.keepOriginal = !root.keepOriginal
            }
            Rectangle {
                visible: root.canInsert
                Layout.fillWidth: true
                Layout.topMargin: Theme.spXs
                Layout.bottomMargin: Theme.spXs
                implicitHeight: 1
                color: Theme.border
            }
            // The chosen destination applies to the converted table and to
            // the alternative actions in the footer.
            Flow {
                visible: root.canInsert
                Layout.fillWidth: true
                spacing: Theme.spXs
                Chip {
                    objectName: "table-import-new-note"
                    text: I18n.t("tableImport.newNote").arg(root.baseName)
                    on: !root.intoCurrent
                    onPicked: root.intoCurrent = false
                }
                Chip {
                    objectName: "table-import-into-current"
                    text: I18n.t("tableImport.intoCurrent")
                    on: root.intoCurrent
                    onPicked: root.intoCurrent = true
                }
            }
        }
    }

    footer: DialogFooter {
        topGap: Theme.spSm
        PillButton {
            objectName: "table-import-original-only"
            small: root.width < Theme.px(500)
            visible: !!root.preview.canAttach
            enabled: !root.loading && !root.submitted
            text: I18n.t("tableImport.fileOnly")
            onClicked: root.run(false, true)
        }
        PillButton {
            objectName: "table-import-as-text"
            small: root.width < Theme.px(500)
            visible: root.isText
            enabled: !root.loading && !root.submitted
            text: I18n.t("tableImport.asText")
            onClicked: root.run(true, false)
        }
        PillButton {
            id: cancelTable
            objectName: "table-import-cancel"
            small: root.width < Theme.px(500)
            text: I18n.t("common.cancel")
            onClicked: root.close()
        }
        PillButton {
            id: importTable
            objectName: "table-import-go"
            small: root.width < Theme.px(500)
            text: I18n.t("tableImport.import")
            primary: true
            solid: Style.fills
            enabled: root.isTable && !root.loading && !root.submitted
            onClicked: root.run(false, false)
        }
    }
}
