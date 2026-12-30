pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// A table or a text file attached to a task or linked from a note, shown in
// the app (APP-315): .csv / .tsv / .xlsx as a grid (sheets on tabs), .txt as
// text, .log as a log. Read only; "Open outside" hands the file to its own
// program. A cell too long for its column is read in full under the grid.
QQC.Dialog {
    id: root
    objectName: "file-viewer"
    PopupArrival { popup: root }

    property string attId: ""
    property string owner: ""
    property var _openPrompt: null
    Component { id: prompt; AttachmentOpenDialog {} }
    function openOutside() {
        const id = root.attId;
        if (!id || root.owner !== AppController.activeProfileId || AppController.openAttachment(id, false, true) !== "confirm") return;
        if (!root._openPrompt) root._openPrompt = prompt.createObject(root);
        root._openPrompt.ask(id, fileTitle.text || id);
    }
    property var preview: ({})
    // Install the syntax before the first block arrives. A new search page
    // in the same file should not clear the selection or rewrite its text.
    function installTextPage() {
        if (!textView || !fileSyntax) return;
        const plain = root.preview.kind === "text";
        const language = plain ? String(root.preview.language || "") : "";
        if (fileSyntax.language !== language) {
            if (textView.length) textView.text = "";
            fileSyntax.language = language;
        }
        textView.text = plain ? String(root.preview.text || "") : "";
    }
    onPreviewChanged: installTextPage()
    Component.onCompleted: installTextPage()
    property int sheetIndex: 0
    // The cell picked to be read in full: "" for none.
    property string cellText: ""

    readonly property bool isTable: root.preview.kind === "table"
    readonly property var sheets: root.preview.sheets || []
    readonly property var sheet: root.sheets.length > 0 ? root.sheets[Math.min(root.sheetIndex, root.sheets.length - 1)] : ({ rows: [], total: 0, columns: 0 })
    readonly property var rows: root.sheet.rows || []

    // The name the file was attached under; the stored one is its hash.
    property string displayName: ""
    property string session: ""
    property bool reading: false
    property bool goToEnd: false
    property int cellRow: -1
    property int cellColumn: -1
    property int cellPart: 0
    property int cellParts: 1
    property var arrivingCell: null
    readonly property int page: Number(root.preview.page || 0)
    readonly property int pages: Number(root.preview.pages || 1)
    readonly property int columnPage: Number(root.preview.columnPage || 0)
    readonly property int columnPages: Number(root.preview.columnPages || 1)

    function release() {
        root.imageChoices = [];
        if (root._openPrompt) root._openPrompt.close();
        cellMenu.close();
        if (root.session) AppController.closeAttachmentSession(root.session);
        root.session = "";
        root.reading = false;
        root.goToEnd = false;
        root.arrivingCell = null;
        fileFind.dismiss();
    }
    function show(id, name, options) {
        root.release();
        root.owner = AppController.activeProfileId;
        root.images = [];
        root._fetch = ({});
        root.attId = id;
        root.displayName = String(name || "");
        root.sheetIndex = 0;
        root.cellText = "";
        root.preview = ({});
        root.reading = true;
        root.session = AppController.openAttachmentSession(id, options || {});
        root._resetZoom();
        root.open();
    }
    function request(options) {
        if (!root.session) return;
        cellMenu.close();
        root.reading = true;
        AppController.requestAttachmentPage(root.session, options);
    }
    function go(page, column, sheet) {
        if (root.reading || !root.session) return;
        fileFind.dismiss();
        root.request({ page, columnPage: column, sheet });
    }
    function moveCell(row, col) {
        if (root.reading) return;
        let page = root.page, column = root.columnPage;
        if (row < 0 && page > 0) { page--; row = Number.MAX_SAFE_INTEGER; }
        else if (row >= root.rows.length && page + 1 < root.pages) { page++; row = 1; }
        if (col < 0 && column > 0) { column--; col = Number.MAX_SAFE_INTEGER; }
        else if (col >= root.sheet.columns && column + 1 < root.columnPages) { column++; col = 0; }
        if (page === root.page && column === root.columnPage) {
            root.selectCell(row, col, 0);
        } else {
            root.arrivingCell = { row, col };
            root.go(page, column, root.sheetIndex);
        }
    }
    function selectCell(row, col, part) {
        if (!root.isTable || !root.rows.length || !root.sheet.columns || !root.session) return;
        root.cellRow = Math.max(0, Math.min(row, root.rows.length - 1));
        root.cellColumn = Math.max(0, Math.min(col, root.sheet.columns - 1));
        grid.currentIndex = root.cellRow;
        grid.positionViewAtIndex(root.cellRow, ListView.Contain);
        let x = 0;
        for (let i = 0; i < root.cellColumn; ++i) x += gridBox.widths[i];
        const w = gridBox.widths[root.cellColumn] || 0;
        if (x < grid.contentX || x + w > grid.contentX + grid.width)
            grid.contentX = Math.min(x, Math.max(0, x + w - grid.width));
        const selected = root.preview.focusCell && row === root.preview.focusRow && col === root.preview.focusColumn
            && part === root.preview.focusPart;
        const cell = selected ? root.preview.focusCell : AppController.attachmentCell(root.session, root.sheetIndex,
            root.cellRow > 0 ? root.cellRow + root.preview.rowBase : 0,
            root.cellColumn + root.preview.firstColumn, part || 0);
        root.cellText = cell.text || "";
        root.cellPart = cell.part || 0;
        root.cellParts = cell.parts || 1;
        const start = cell.matchStart ?? -1;
        cellArea.deselect();
        if (start >= 0) cellArea.select(start, start + cell.matchLength);
        const page = root.preview;
        Qt.callLater(() => {
            if (page !== root.preview || root.cellRow !== row || root.cellColumn !== col || root.cellPart !== part) return;
            const flick = cellScroll.contentItem as Flickable;
            if (!flick) return;
            flick.contentY = start < 0 ? 0 : Math.max(0, Math.min(flick.contentHeight - flick.height,
                cellArea.positionToRectangle(start).y - flick.height / 2));
        });
    }
    function copyCell() {
        if (!root.isTable || root.cellRow < 0 || !root.session || !root.cellText) return;
        AppController.attachmentCell(root.session, root.sheetIndex,
            root.cellRow > 0 ? root.cellRow + root.preview.rowBase : 0, root.cellColumn + root.preview.firstColumn, 0, true);
        AppController.showToast(I18n.t("viewer.copied"));
    }
    function openCellMenu(x: real, y: real): void {
        if (root.reading || !root.isTable || !root.rows.length || !root.sheet.columns) return;
        grid.forceActiveFocus(Qt.OtherFocusReason);
        if (root.cellRow < 0) root.selectCell(0, 0, 0);
        if (x < 0 || y < 0) {
            x = Theme.spMd - grid.contentX;
            for (let i = 0; i < root.cellColumn; ++i) x += gridBox.widths[i];
            y = (root.cellRow + 1) * Theme.rowH - grid.contentY;
        }
        cellMenu.popup(grid, Math.max(0, Math.min(grid.width, x)), Math.max(0, Math.min(grid.height, y)));
    }
    function focusPage() {
        if (root.preview.kind === "text") {
            const source = Number(root.preview.sourceOffset ?? -1);
            textView.cursorPosition = source >= 0 ? source : (root.goToEnd ? textView.length : 0);
            textView.forceActiveFocus();
            const flick = fileScroll.contentItem as Flickable;
            if (flick) flick.contentY = root.goToEnd ? Math.max(0, flick.contentHeight - flick.height) : 0;
            if (source >= 0) Qt.callLater(root.revealSource);
        } else if (root.choosingImage) {
            imageChoice.forceActiveFocus(Qt.TabFocusReason);
        } else if (root.isTable) {
            grid.forceActiveFocus();
        } else {
            body.forceActiveFocus();
        }
        root.goToEnd = false;
    }
    function revealSource() {
        const at = Number(root.preview.sourceOffset ?? -1);
        if (!root.opened || at < 0 || textView.cursorPosition !== at) return;
        const end = textView.text.indexOf("\n", at);
        const to = Math.min(end < 0 ? textView.length : end, at + 150);
        // Put the caret at the start, even in a long, wrapped log record.
        textView.select(to, at);
        const flick = fileScroll.contentItem as Flickable;
        if (flick) flick.contentY = Math.max(0, Math.min(textView.y + textView.positionToRectangle(at).y - flick.height / 3,
                                                       Math.max(0, flick.contentHeight - flick.height)));
    }
    function createIncident() {
        const at = Number(root.preview.offset || 0) + textView.selectionStart;
        const symptom = textView.text.substring(textView.selectionStart, textView.selectionEnd);
        if (!AppController.saveAttachmentIncident(root.session, root.displayName, at, symptom)) {
            AppController.showToast(I18n.t("notes.incident.stale"));
            return;
        }
        root.close();
    }
    Connections {
        target: AppController
        enabled: root.visible || root.session.length > 0
        function onActiveProfileChanged() { if (root.owner !== AppController.activeProfileId) root.close(); }
        function onAttachmentPageReady(token: string, page: var) { root.receivePage(token, page); }
    }
    function receivePage(token: string, page: var): void {
        if (!root.session || token !== root.session || root.owner !== AppController.activeProfileId) return;
        root.reading = false;
        if (page.query !== undefined && (!fileFind.visible || page.query !== fileFind.query || page.sensitive !== fileFind.caseSensitive))
            return;
        root.cellText = "";
        root.cellRow = -1;
        root.cellColumn = -1;
        root.preview = page;
        if (page.sourceOffset === -1) AppController.showToast(I18n.t("notes.incident.moved"));
        root.sheetIndex = Number(page.sheetIndex || 0);
        if (page.kind === "image") root.images = [{ attId: root.attId, name: root.displayName }];
        if (root.isTable) {
            grid.contentX = 0;
            grid.contentY = 0;
            if (page.focusRow >= 0) root.selectCell(page.focusRow, page.focusColumn, page.focusPart || 0);
            else if (root.arrivingCell) root.selectCell(root.arrivingCell.row, root.arrivingCell.col, 0);
            root.arrivingCell = null;
        }
        if (page.query !== undefined) {
            fileFind.present(page.search || {});
            Qt.callLater(() => { if (fileFind.visible) fileFind._reveal(); });
        } else if (root.opened) {
            root.focusPage();
        }
    }

    // ── pictures (dogfood 2026-10-21) ──
    // A picture opened from a text, whole and zoomable, with the text's (or
    // the ticket's) other pictures a ← / → away: [{attId, name, taskId,
    // attachmentId}]. A ticket's picture not stored yet (attId empty) is
    // fetched whole when it is shown, once (AppController.trackerImage).
    property var images: []
    property int imageIndex: 0
    // {loading, error} of a ticket's picture on its way.
    property var _fetch: ({})
    readonly property bool isImage: !root.choosingImage && root.images.length > 0
    readonly property bool imageLoading: root.isImage && (root._fetch.loading === true || pic.status === Image.Loading)
    readonly property string imageError: {
        if (!root.isImage) return "";
        const code = String(root._fetch.error || "");
        if (code.length > 0) {
            const known = code === "missing" || code === "notConnected" || code === "tooBig" || code === "failed"
                                || code === "off" || code === "paused";
            return I18n.t("viewer.image.failed").arg(known ? I18n.t("notes.image.tracker." + code) : code);
        }
        if (pic.status === Image.Error) return I18n.t("viewer.image.failed").arg(I18n.t("notes.image.missing"));
        return "";
    }
    // Fitted to the window (never blown up past its size), or at `zoom`.
    property bool fit: true
    property real zoom: 1
    readonly property real fitScale: pic.implicitWidth > 0 && pic.implicitHeight > 0
        ? Math.min(1, imgFlick.width / pic.implicitWidth, imgFlick.height / pic.implicitHeight) : 1
    readonly property real scaleNow: root.fit ? root.fitScale : root.zoom

    // With only a name and several matching tracker images, collect an
    // exact choice before trying to load anything.
    property var imageChoices: []
    readonly property bool choosingImage: root.imageChoices.length > 0
    function showImages(list, index) {
        root.release();
        root.owner = AppController.activeProfileId;
        root.images = list || [];
        if (root.images.length === 0) return;
        root.sheetIndex = 0;
        root.cellText = "";
        if (Array.isArray(index)) {
            root.attId = "";
            root.preview = ({});
            root._fetch = ({});
            root.displayName = I18n.t("viewer.image.choose");
            root.imageChoices = index;
            imageChoice.currentIndex = 0;
        } else {
            root.imageIndex = Math.max(0, Math.min(Number(index) || 0, root.images.length - 1));
            root._loadImage();
        }
        root.open();
    }
    function chooseImage(at) {
        if (!root.opened || root.owner !== AppController.activeProfileId || !root.imageChoices.includes(at)) return;
        root.imageChoices = [];
        root.imageIndex = at;
        root._loadImage();
        root.focusPage();
    }
    function stepImage(delta) {
        if (root.images.length < 2) return;
        root.imageIndex = (root.imageIndex + delta + root.images.length) % root.images.length;
        root._loadImage();
    }
    function _resetZoom() {
        root.fit = true;
        root.zoom = 1;
    }
    function _loadImage() {
        root._resetZoom();
        root._refreshImage();
    }
    // The shown picture again: a ticket's on its way may have arrived.
    function _refreshImage() {
        if (root.owner !== AppController.activeProfileId) return;
        const it = root.images[root.imageIndex] || {};
        let id = String(it.attId || "");
        if (id.length === 0 && String(it.taskId || "").length > 0 && String(it.attachmentId || "").length > 0) {
            const st = AppController.trackerImage(it.taskId, it.attachmentId);
            id = String(st.attId || "");
            root._fetch = id.length > 0 ? ({}) : st;
            if (id.length > 0) {
                const list = root.images.slice();
                list[root.imageIndex] = Object.assign({}, it, { attId: id });
                root.images = list;
            }
        } else {
            root._fetch = ({});
        }
        root.attId = id;
        root.displayName = String(it.name || "");
        root.preview = id.length > 0 ? AppController.attachmentPreview(id) : ({ kind: "none" });
    }
    Connections {
        target: AppController
        enabled: root.opened && root.isImage && root.attId.length === 0
        function onTrackerImagesChanged() { root._refreshImage(); }
    }
    // Zoomed about the middle of what is in view.
    function zoomBy(factor) {
        if (!root.isImage || pic.implicitWidth <= 0) return;
        const cx = (imgFlick.contentX + imgFlick.width / 2) / Math.max(1, imgFlick.contentWidth);
        const cy = (imgFlick.contentY + imgFlick.height / 2) / Math.max(1, imgFlick.contentHeight);
        root.zoom = Math.max(0.05, Math.min(8, root.scaleNow * factor));
        root.fit = false;
        imgFlick.contentX = Math.max(0, Math.min(imgFlick.contentWidth - imgFlick.width, cx * imgFlick.contentWidth - imgFlick.width / 2));
        imgFlick.contentY = Math.max(0, Math.min(imgFlick.contentHeight - imgFlick.height, cy * imgFlick.contentHeight - imgFlick.height / 2));
    }
    function actualSize() {
        root.zoom = 1;
        root.fit = false;
    }
    function toggleFit() {
        if (root.fit) root.actualSize();
        else root._resetZoom();
    }
    // The picture's keys; anything else is the dialog's (Esc closes it).
    function imageKey(event) {
        if (!root.isImage) return;
        const mods = event.modifiers & ~Qt.KeypadModifier;
        if (mods !== Qt.NoModifier && mods !== Qt.ShiftModifier && mods !== Qt.ControlModifier) return;
        switch (event.key) {
        case Qt.Key_Left: root.stepImage(-1); break;
        case Qt.Key_Right: root.stepImage(1); break;
        case Qt.Key_Plus:
        case Qt.Key_Equal: root.zoomBy(1.25); break;
        case Qt.Key_Minus:
        case Qt.Key_Underscore: root.zoomBy(0.8); break;
        case Qt.Key_0: root._resetZoom(); break;
        case Qt.Key_1: root.actualSize(); break;
        default: return;
        }
        event.accepted = true;
    }
    onOpened: root.focusPage()
    onAboutToHide: root.release()
    function dismissTop() {
        if (fileFind.visible) fileFind.close();
        else root.close();
    }
    onClosed: {
        root.images = [];
        root._fetch = ({});
        root.preview = ({});
        root.cellText = "";
    }

    modal: true
    // The search bar stays open when the user clicks a result, the grid,
    // or a toolbar button. Escape dismisses it before the modal itself.
    closePolicy: QQC.Popup.CloseOnPressOutside | (fileFind.visible ? 0 : QQC.Popup.CloseOnEscape)
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    readonly property bool compact: !!parent && (parent.width < Theme.px(860) || parent.height < Theme.px(640))
    readonly property int frameGap: compact ? Theme.spSm : Theme.sp3xl
    readonly property bool stackActions: width < Theme.px(root.isImage ? 750 : 615)
    // Keep room for Find so a short log stays put when the bar opens.
    // Only use the small frame for a whole, short document, never a page of
    // a large file. The width is independent of line wrapping.
    readonly property bool shortText: root.preview.kind === "text" && root.pages === 1
        && Number(root.preview.lineCount || 0) <= 20 && String(root.preview.text || "").length <= 2048
    // Size a complete short sheet independently from the current cell. A
    // click on a neighbour or opening Find must not move the dialog.
    readonly property bool shortTable: root.isTable && root.sheets.length === 1
        && root.pages === 1 && root.columnPages === 1 && root.rows.length > 0
        && root.rows.length <= 10 && Number(root.sheet.columns || 0) <= 10
    width: choosingImage ? Theme.popupWidth(Theme.px(560), parent)
                         : Math.max(1, Math.min(parent ? parent.width - 2 * frameGap : Theme.px(1100),
                                                 shortTable ? Math.max(Theme.px(760), Math.min(Theme.px(1200), gridBox.naturalWidth + 2 * padding + 2))
                                                            : Theme.px(shortText ? 780 : 1400)))
    height: choosingImage ? Theme.popupHeight(implicitHeaderHeight + 2 * padding + Math.min(7, imageChoices.length) * Theme.rowH, parent)
                          : Math.max(1, Math.min(parent ? parent.height - 2 * frameGap : Theme.px(800),
                              shortTable ? implicitHeaderHeight + 2 * padding + 2 * Theme.spMd
                                  + (Math.max(3, root.rows.length) + 2) * Theme.rowH + Theme.spSm
                              : shortText ? implicitHeaderHeight + 2 * padding + fileFind.implicitHeight
                                  + 3 * Theme.spMd + Math.max(Theme.rowH * 2, Math.ceil(textView.contentHeight)
                                      + textView.topPadding + textView.bottomPadding) : Infinity))
    padding: compact ? Theme.spMd : Theme.inset
    background: ModalSurface {}

    header: GridLayout {
        Keys.onEscapePressed: event => {
            if (fileFind.visible) fileFind.close();
            else event.accepted = false;
        }
        columns: root.stackActions ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spSm
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: root.padding
            Layout.rightMargin: root.stackActions ? root.padding : 0
            Layout.topMargin: root.padding
            spacing: Theme.spMd
            Icon {
                visible: !root.choosingImage
                name: root.isImage ? "image" : root.isTable ? "list" : "doc"
                color: Theme.accent
                size: Theme.fsLg
            }
            Text {
                id: fileTitle
                objectName: "file-viewer-title"
                QQC.ContextMenu.menu: AttachmentMenu {
                    attachmentId: root.attId
                    fileName: fileTitle.text
                    external: true
                    onOpenRequested: root.openOutside()
                }
                Layout.fillWidth: true
                text: root.displayName.length > 0 ? root.displayName : String(root.preview.name || root.attId)
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwTitle
                HoverHandler { id: titleHover }
                QQC.ToolTip.visible: fileTitle.truncated && titleHover.hovered
                QQC.ToolTip.delay: 450
                QQC.ToolTip.text: fileTitle.text
            }
            Text {
                objectName: "file-viewer-count"
                visible: root.isImage && root.images.length > 1
                textFormat: Text.PlainText
                text: I18n.t("viewer.count").arg(root.imageIndex + 1).arg(root.images.length)
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        Flow {
            Layout.fillWidth: root.stackActions
            Layout.leftMargin: root.stackActions ? root.padding : 0
            Layout.rightMargin: root.padding
            Layout.topMargin: root.stackActions ? 0 : root.padding
            spacing: root.compact ? Theme.spSm : Theme.spMd
            PillButton {
                objectName: "file-viewer-prev"
                visible: root.isImage && root.images.length > 1
                text: "←"
                Accessible.name: I18n.t("viewer.prev")
                onClicked: root.stepImage(-1)
            }
            PillButton {
                objectName: "file-viewer-next"
                visible: root.isImage && root.images.length > 1
                text: "→"
                Accessible.name: I18n.t("viewer.next")
                onClicked: root.stepImage(1)
            }
            PillButton {
                objectName: "file-viewer-fit"
                visible: root.isImage && root.attId.length > 0
                // What a press switches to.
                text: root.fit ? I18n.t("viewer.actual") : I18n.t("viewer.fit")
                onClicked: root.toggleFit()
            }
            PillButton {
                objectName: "file-viewer-find"
                visible: body.searchable
                small: root.stackActions
                text: I18n.t(root.stackActions ? "notes.filter.short" : "viewer.find")
                actionHint: I18n.t("viewer.find") + "  " + AppController.keyText("Ctrl+F")
                onClicked: fileFind.open()
            }
            PillButton {
                objectName: "file-viewer-outside"
                small: root.stackActions
                visible: root.attId.length > 0
                text: I18n.t("viewer.openOutside")
                onClicked: root.openOutside()
            }
            PillButton {
                objectName: "file-viewer-close"
                small: root.stackActions
                text: I18n.t("viewer.close")
                onClicked: root.close()
            }
        }
    }

    contentItem: ColumnLayout {
        id: body
        spacing: Theme.spMd
        focus: true
        readonly property bool searchable: root.preview.kind === "text" || root.isTable
        Keys.onShortcutOverride: event => {
            if (body.searchable && (event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious)))
                event.accepted = true;
        }
        Keys.onPressed: event => {
            if (body.searchable && (event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious))) {
                fileFind.repeat(event.matches(StandardKey.FindPrevious) ? -1 : 1);
                event.accepted = true;
            } else if (event.key === Qt.Key_Escape && fileFind.visible) {
                fileFind.close();
                event.accepted = true;
            } else root.imageKey(event);
        }
        // A popup is not a window item on all Qt backends. Scope the
        // fallback shortcut to the visible content, e.g. for toolbar focus.
        Shortcut {
            sequences: [StandardKey.Find]
            enabled: root.opened && body.searchable
            onActivated: fileFind.open()
        }
        Shortcut {
            sequence: "Ctrl+PgDown"
            enabled: root.opened && !root.reading && root.page + 1 < root.pages
            onActivated: root.go(root.page + 1, root.columnPage, root.sheetIndex)
        }
        Shortcut {
            sequence: "Ctrl+PgUp"
            enabled: root.opened && !root.reading && root.page > 0
            onActivated: root.go(root.page - 1, root.columnPage, root.sheetIndex)
        }
        QQC.ProgressBar {
            Layout.fillWidth: true
            visible: root.reading
            indeterminate: root.reading
        }

        ListView {
            id: imageChoice
            objectName: "file-viewer-image-choice"
            visible: root.choosingImage
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.imageChoices
            QQC.ScrollBar.vertical: ThinScrollBar {}
            Keys.onReturnPressed: e => { if (!e.isAutoRepeat) root.chooseImage(model[currentIndex]); }
            Keys.onEnterPressed: e => { if (!e.isAutoRepeat) root.chooseImage(model[currentIndex]); }
            delegate: QQC.ItemDelegate {
                id: choiceRow
                required property int modelData
                readonly property var file: root.images[modelData] || ({})
                objectName: "file-viewer-image-" + modelData
                width: imageChoice.width
                height: Theme.rowH
                focusPolicy: Qt.NoFocus
                highlighted: ListView.isCurrentItem
                hoverEnabled: true
                text: String(file.name || "") + " · " + String(file.attachmentId || file.attId || modelData + 1)
                background: Rectangle {
                    color: choiceRow.highlighted || choiceRow.hovered ? Theme.rowHighlight : "transparent"
                    radius: Theme.radiusSm
                }
                contentItem: Text {
                    text: choiceRow.text
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    elide: Text.ElideMiddle
                    verticalAlignment: Text.AlignVCenter
                }
                onClicked: root.chooseImage(modelData)
            }
        }

        // Sheets of a workbook.
        ListView {
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.rowH
            visible: root.isTable && root.sheets.length > 1
            spacing: Theme.spXs
            orientation: ListView.Horizontal
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.sheets
            currentIndex: root.sheetIndex
            delegate: PillButton {
                required property var modelData
                required property int index
                objectName: "file-viewer-sheet-" + index
                small: true
                selected: index === root.sheetIndex
                text: String(modelData.name || "")
                onClicked: root.go(0, 0, index)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: String(root.preview.error || "").length > 0
            textFormat: Text.PlainText
            text: String(root.preview.error || "")
            wrapMode: Text.Wrap
            color: Theme.danger
            font.pixelSize: Theme.fsMd
        }

        // A picture opened from a text (dogfood 2026-10-20): whole, fitted
        // to the dialog and never blown up past its own size, or zoomed
        // (+ − / Ctrl+wheel) and dragged about (2026-10-21).
        Item {
            id: imageBox
            objectName: "file-viewer-image-box"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.isImage
            Flickable {
                id: imgFlick
                objectName: "file-viewer-flick"
                anchors.fill: parent
                clip: true
                contentWidth: Math.max(width, pic.width)
                contentHeight: Math.max(height, pic.height)
                boundsBehavior: Flickable.StopAtBounds
                interactive: pic.width > width + 0.5 || pic.height > height + 0.5
                QQC.ScrollBar.vertical: ThinScrollBar {}
                QQC.ScrollBar.horizontal: ThinScrollBar {}
                Image {
                    id: pic
                    objectName: "file-viewer-image"
                    // Its own size: never the small copy a text drew.
                    source: root.isImage && root.preview.kind === "image" ? String(root.preview.url || "") : ""
                    asynchronous: true
                    smooth: true
                    mipmap: root.scaleNow < 1
                    width: pic.implicitWidth * root.scaleNow
                    height: pic.implicitHeight * root.scaleNow
                    x: Math.max(0, (imgFlick.width - width) / 2)
                    y: Math.max(0, (imgFlick.height - height) / 2)
                }
                // Ctrl+wheel zooms; the wheel alone scrolls.
                MouseArea {
                    objectName: "file-viewer-wheel"
                    QQC.ContextMenu.menu: AttachmentMenu {
                        attachmentId: root.attId
                        fileName: fileTitle.text
                        external: true
                        onOpenRequested: root.openOutside()
                    }
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    cursorShape: imgFlick.interactive ? (imgFlick.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
                    // The wheel over a picture that fits walks the gallery,
                    // a notch a picture (owner, 2026-10-23).
                    property real _notch: 0
                    onWheel: (wheel) => {
                        const fits = root.fit || (imgFlick.contentHeight <= imgFlick.height + 1 && imgFlick.contentWidth <= imgFlick.width + 1);
                        if (!(wheel.modifiers & Qt.ControlModifier) && fits && root.images.length > 1 && wheel.angleDelta.y !== 0) {
                            _notch += wheel.angleDelta.y;
                            if (Math.abs(_notch) >= 120) {
                                root.stepImage(_notch > 0 ? -1 : 1);
                                _notch = 0;
                            }
                            wheel.accepted = true;
                            return;
                        }
                        if (!(wheel.modifiers & Qt.ControlModifier) || wheel.angleDelta.y === 0) {
                            wheel.accepted = false;
                            return;
                        }
                        root.zoomBy(wheel.angleDelta.y > 0 ? 1.25 : 0.8);
                    }
                }
            }
            QQC.BusyIndicator {
                objectName: "file-viewer-loading"
                anchors.centerIn: parent
                running: root.imageLoading && root.imageError.length === 0
                visible: running
            }
            Text {
                objectName: "file-viewer-loading-text"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.verticalCenter
                anchors.topMargin: Theme.sp3xl
                visible: root._fetch.loading === true && root.imageError.length === 0
                textFormat: Text.PlainText
                text: I18n.t("viewer.image.loading")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            Text {
                objectName: "file-viewer-image-error"
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 2 * Theme.spLg)
                visible: root.imageError.length > 0
                text: root.imageError
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
        }
        Text {
            Layout.fillWidth: true
            visible: root.isImage
            text: I18n.t("viewer.image.keys") + (root.attId.length > 0 && !root.fit ? " · " + Math.round(root.scaleNow * 100) + "%" : "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }

        // ── the grid ──
        Rectangle {
            id: gridBox
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.isTable
            color: Theme.bg
            border.color: Theme.border
            border.width: 1
            radius: Theme.radiusMd
            clip: true

            FontMetrics { id: fm; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
            // Measure a bounded sample once per page. Distribute spare space
            // without re-reading every cell when resizing the window.
            readonly property var measuredWidths: {
                const w = [];
                const n = root.sheet.columns || 0;
                for (let c = 0; c < n; c++) w.push(Theme.px(60));
                for (let r = 0; r < Math.min(root.rows.length, 60); r++) {
                    const row = root.rows[r];
                    for (let c = 0; c < row.length; c++) {
                        const label = String(row[c]).substring(0, 80).replace(/\s*\n\s*/g, " ");
                        w[c] = Math.max(w[c], Math.min(Theme.px(340), Math.ceil(fm.advanceWidth(label)) + 2 * Theme.spMd + 3));
                    }
                }
                return w;
            }
            readonly property real naturalWidth: measuredWidths.reduce((s, v) => s + v, 0)
            readonly property var widths: {
                const extra = Math.floor(width - 2 - naturalWidth);
                const n = measuredWidths.length;
                if (extra <= 0 || !n) return measuredWidths;
                return measuredWidths.map((v, i) => v + Math.floor(extra / n) + (i < extra % n ? 1 : 0));
            }
            readonly property real total: widths.reduce((s, v) => s + v, 0)

            ListView {
                id: grid
                objectName: "file-viewer-grid"
                anchors.fill: parent
                anchors.margins: 1
                anchors.topMargin: fileFind.visible && root.isTable ? fileFind.height + 2 * Theme.spMd : 1
                clip: true
                model: root.rows
                keyNavigationEnabled: false
                AttachmentMenu {
                    id: cellMenu
                    objectName: "file-cell-menu"
                    attachmentId: root.attId
                    fileName: fileTitle.text
                    external: true
                    onOpenRequested: root.openOutside()
                    AppMenuSeparator {}
                    AppMenuItem {
                        objectName: "file-cell-menu-copy"
                        text: I18n.t("viewer.copyCell")
                        keyText: AppController.keyText("Ctrl+C")
                        enabled: root.cellText.length > 0
                        onTriggered: root.copyCell()
                    }
                }
                Keys.onPressed: event => {
                    let r = Math.max(0, root.cellRow), c = Math.max(0, root.cellColumn);
                    if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                        if (!event.isAutoRepeat) root.openCellMenu(-1, -1);
                    } else if (event.matches(StandardKey.Copy)) {
                        root.copyCell();
                    } else if (event.matches(StandardKey.Find)) {
                        fileFind.open();
                    } else if (event.modifiers === Qt.NoModifier) {
                        if (event.key === Qt.Key_Left) c--;
                        else if (event.key === Qt.Key_Right) c++;
                        else if (event.key === Qt.Key_Up) r--;
                        else if (event.key === Qt.Key_Down) r++;
                        else if (event.key === Qt.Key_PageUp) r -= Math.max(1, Math.floor(grid.height / Theme.rowH) - 1);
                        else if (event.key === Qt.Key_PageDown) r += Math.max(1, Math.floor(grid.height / Theme.rowH) - 1);
                        else if (event.key === Qt.Key_Home) c = 0;
                        else if (event.key === Qt.Key_End) c = root.sheet.columns - 1;
                        else return;
                        root.moveCell(r, c);
                    } else return;
                    event.accepted = true;
                }
                function revealSelectedRow() {
                    if (root.cellRow >= 0 && root.cellRow < count && visible && height > 0)
                        positionViewAtIndex(root.cellRow, ListView.Contain);
                }
                onHeightChanged: if (root.cellRow >= 0) Qt.callLater(revealSelectedRow)
                contentWidth: Math.max(width, gridBox.total)
                flickableDirection: Flickable.HorizontalAndVerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
                QQC.ScrollBar.horizontal: ThinScrollBar { cue: true }
                delegate: Row {
                    id: rowItem
                    required property var modelData
                    required property int index
                    readonly property bool head: index === 0
                    Repeater {
                        model: rowItem.modelData
                        delegate: Rectangle {
                            id: cellBox
                            required property var modelData
                            required property int index
                            width: gridBox.widths[index] || Theme.px(60)
                            height: Theme.rowH
                            readonly property bool chosen: rowItem.index === root.cellRow && index === root.cellColumn
                            color: chosen ? Theme.workFill : rowItem.head ? Theme.panel2
                                 : cellHover.hovered ? Theme.withAlpha(Theme.text, 0.06) : Theme.bg
                            HoverHandler { id: cellHover }
                            border.color: chosen ? Theme.focusRing : Theme.border
                            border.width: 1
                            Text {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spMd
                                anchors.rightMargin: Theme.spMd
                                verticalAlignment: Text.AlignVCenter
                                text: String(cellBox.modelData).replace(/\s*\n\s*/g, " ")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: rowItem.head ? Theme.fwTitle : Theme.fwBody
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: mouse => {
                                    if (root.reading) return;
                                    grid.forceActiveFocus();
                                    root.selectCell(rowItem.index, cellBox.index, 0);
                                    if (mouse.button === Qt.RightButton || (Qt.platform.os === "osx" && (mouse.modifiers & Qt.MetaModifier))) {
                                        const at = cellBox.mapToItem(grid, mouse.x, mouse.y);
                                        root.openCellMenu(at.x, at.y);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            visible: root.isTable && root.cellText.length > 0
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                color: Theme.textDim
                font.pixelSize: Theme.fsXs
                text: I18n.t("viewer.cell")
                    .arg((root.cellRow > 0 ? Number(root.preview.rowBase || 0) : 0) + root.cellRow + 1)
                    .arg(root.cellColumn + Number(root.preview.firstColumn || 0) + 1)
            }
            PillButton {
                visible: root.cellParts > 1
                text: "‹"
                enabled: root.cellPart > 0
                onClicked: root.selectCell(root.cellRow, root.cellColumn, root.cellPart - 1)
            }
            Text {
                visible: root.cellParts > 1
                text: I18n.t("viewer.count").arg(root.cellPart + 1).arg(root.cellParts)
                color: Theme.textDim
                font.pixelSize: Theme.fsXs
            }
            PillButton {
                visible: root.cellParts > 1
                text: "›"
                enabled: root.cellPart + 1 < root.cellParts
                onClicked: root.selectCell(root.cellRow, root.cellColumn, root.cellPart + 1)
            }
            PillButton {
                text: I18n.t("viewer.copyCell")
                onClicked: root.copyCell()
            }
        }

        // The cell clicked, in full and selectable.
        Rectangle {
            objectName: "file-viewer-cell"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(220), cellArea.implicitHeight + 2 * Theme.spSm,
                Math.max(Theme.rowH, body.height - 2 * Theme.rowH - 5 * Theme.spMd
                    - (fileFind.visible ? fileFind.implicitHeight + 2 * Theme.spMd : 0)))
            visible: root.isTable && root.cellText.length > 0
            color: Theme.panel2
            border.color: Theme.border
            border.width: 1
            radius: Theme.radiusMd
            QQC.ScrollView {
                id: cellScroll
                anchors.fill: parent
                anchors.margins: Theme.spSm
                QQC.TextArea {
                    id: cellArea
                    persistentSelection: true
                    Keys.onPressed: event => {
                        if (!DesktopKeys.pageByKey(cellScroll.contentItem as Flickable, event, cellArea))
                            DesktopKeys.atEdge(cellArea, event);
                    }
                    QQC.ContextMenu.menu: TextEditMenu { editor: cellArea; attachmentId: root.attId }
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    text: root.cellText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    background: Item {}
                }
            }
        }

        // ── a text or a log ──
        Rectangle {
            id: textBox
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.preview.kind === "text"
            color: Theme.bg
            border.color: Theme.border
            radius: Theme.radiusMd
            QQC.ScrollView {
                id: fileScroll
                anchors.fill: parent
                anchors.margins: Theme.spXs
                anchors.topMargin: fileFind.visible && !root.isTable ? fileFind.height + 2 * Theme.spMd : Theme.spXs
                clip: true
                QQC.TextArea {
                    id: textView
                    Keys.onShortcutOverride: event => {
                        if (event.matches(StandardKey.Find)) event.accepted = true;
                    }
                    Keys.onPressed: event => {
                        if (event.matches(StandardKey.Find)) {
                            event.accepted = true;
                            fileFind.open();
                        } else if (event.matches(StandardKey.MoveToStartOfDocument) && root.page > 0) {
                            event.accepted = true;
                            root.go(0, 0, 0);
                        } else if (event.matches(StandardKey.MoveToEndOfDocument) && root.page + 1 < root.pages) {
                            event.accepted = true;
                            root.goToEnd = true;
                            root.go(root.pages - 1, 0, 0);
                        } else if (event.modifiers === Qt.NoModifier && event.key === Qt.Key_PageUp
                                   && !root.reading && textView.cursorPosition === 0 && root.page > 0) {
                            root.goToEnd = true;
                            root.go(root.page - 1, 0, 0);
                            event.accepted = true;
                        } else if (event.modifiers === Qt.NoModifier && event.key === Qt.Key_PageDown
                                   && textView.cursorPosition === textView.length && root.page + 1 < root.pages) {
                            root.go(root.page + 1, 0, 0);
                            event.accepted = true;
                        } else if (!DesktopKeys.pageByKey(fileScroll.contentItem as Flickable, event, textView))
                            DesktopKeys.atEdge(textView, event);
                    }
                    objectName: "file-viewer-text"
                    persistentSelection: true
                    QQC.ContextMenu.menu: TextEditMenu {
                        editor: textView
                        attachmentId: root.attId
                        canReport: !root.reading && !root.preview.sourceChanged && AppController.devTools.errorMemory !== false
                        onReportRequested: root.createIncident()
                    }
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    background: Item {}
                    CodeHighlighter {
                        id: fileSyntax
                        target: textView.textDocument // qmllint disable missing-type
                        palette: Theme.codePalette
                    }
                }
            }
            NoteFindBar {
                id: fileFind
                objectName: "file-find-bar"
                parent: root.isTable ? gridBox : textBox
                maxWidth: Math.max(1, parent.width - 2 * Theme.spMd)
                placeholder: I18n.t(root.isTable && root.sheets.length > 1 ? "viewer.findCells" : "viewer.find")
                externalSearch: root.session.length > 0
                virtualRows: root.isTable
                onReturnToMatch: grid.forceActiveFocus()
                onSearchRequested: (query, sensitive, anchor, ordinal) => {
                    root.request({ query, sensitive, anchor, ordinal, sheet: root.sheetIndex, page: root.page, columnPage: root.columnPage });
                }
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Theme.spMd
                editor: textView
                flickable: fileScroll.contentItem as Flickable
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.pages > 1 || (root.isTable && (!root.shortTable || !root.cellText.length))
            spacing: Theme.spXs
            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: root.shortTable ? I18n.t("viewer.dimensions").arg(root.rows.length).arg(root.sheet.columns)
                    : root.isTable ? I18n.t("viewer.range").arg(root.rows.length > 1 ? Number(root.preview.rowBase || 0) + 2 : 1)
                        .arg(Number(root.preview.rowBase || 0) + root.rows.length).arg(root.sheet.total || 0)
                        .arg(Number(root.preview.firstColumn || 0) + 1)
                        .arg(Number(root.preview.firstColumn || 0) + Number(root.sheet.columns || 0))
                        .arg(root.preview.columnCount || 0)
                    : I18n.t("viewer.lines").arg(root.preview.firstLine || 1).arg(root.preview.lastLine || 1).arg(root.preview.lineCount || 1)
                color: Theme.textDim
                font.pixelSize: Theme.fsXs
            }
            PillButton {
                visible: root.columnPages > 1
                enabled: !root.reading && root.columnPage > 0
                text: "←"
                Accessible.name: I18n.t("viewer.prevColumns")
                onClicked: root.go(root.page, root.columnPage - 1, root.sheetIndex)
            }
            PillButton {
                visible: root.columnPages > 1
                enabled: !root.reading && root.columnPage + 1 < root.columnPages
                text: "→"
                Accessible.name: I18n.t("viewer.nextColumns")
                onClicked: root.go(root.page, root.columnPage + 1, root.sheetIndex)
            }
            PillButton {
                objectName: "file-page-prev"
                visible: root.pages > 1
                enabled: !root.reading && root.page > 0
                text: "‹"
                Accessible.name: I18n.t("viewer.prevPage")
                onClicked: root.go(root.page - 1, root.columnPage, root.sheetIndex)
            }
            QQC.SpinBox {
                objectName: "file-page-number"
                visible: root.pages > 1
                enabled: !root.reading
                from: 1
                to: root.pages
                value: root.page + 1
                editable: true
                Accessible.name: I18n.t("viewer.page")
                onValueModified: root.go(value - 1, root.columnPage, root.sheetIndex)
            }
            Text {
                visible: root.pages > 1
                text: "/ " + root.pages
                color: Theme.textMuted
                font.pixelSize: Theme.fsXs
            }
            PillButton {
                objectName: "file-page-next"
                visible: root.pages > 1
                enabled: !root.reading && root.page + 1 < root.pages
                text: "›"
                Accessible.name: I18n.t("viewer.nextPage")
                onClicked: root.go(root.page + 1, root.columnPage, root.sheetIndex)
            }
        }
    }
}
