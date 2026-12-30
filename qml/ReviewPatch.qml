pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys
import "PlainText.js" as MdPlain

// Keep code in one native text selection. Gutter controls and diff colours
// are painted only for visible lines, never copied with the text.
ColumnLayout {
    id: view
    required property string path
    required property var lines
    required property var comments
    required property bool loading
    required property bool failed
    required property bool busy
    required property bool canComment
    required property bool showPath
    property bool showMark: false
    property bool showFilename: false
    property bool marked: false
    signal mark()
    required property int anchorRow
    required property var selection
    signal comment(var row)
    signal read(var thread)
    signal nextFile(int step)
    spacing: Theme.spXs

    readonly property var doc: view.lines
    // Keep a normal native selection on short files. For thousands of rows
    // the same TextEdit paints a sliding window, with fixed line pitch,
    // a frozen gutter and horizontal scrolling for long source lines.
    readonly property bool windowed: view.doc.length > 1600
    property int begin: 0
    property int end: 0
    property real wideLine: 0
    readonly property int firstOffset: view.doc.offset(view.begin)
    readonly property int pitch: Math.max(1, code.contentHeight && view.windowed
                                            ? Math.round(code.positionToRectangle(0).height)
                                            : Math.ceil(metrics.boundingRect.height))
    readonly property int block: Math.max(126, Math.ceil(scroll.height / view.pitch) * 2)
    property bool installing: false
    property var installed: null
    property int focusChange: -1
    property int farAnchor: -1
    property int farCursor: -1
    property string emptyReason: ""
    property bool canExpand: false
    property bool partial: false
    signal expand()
    property var returnPlace: null

    // The discussion occupies one gap below its line, never text or fake
    // rows. For a virtualized patch the same gap is present in the global
    // scrollbar even while another slice is installed in the native editor.
    property int discussionRow: -1
    property int discussionHeight: 0
    property alias discussionDock: lineContext
    readonly property bool inlay: view.visible && view.ready
                               && view.discussionRow >= 0 && view.discussionRow < view.doc.length
    readonly property int roomAt: view.inlay && view.discussionRow >= view.begin && view.discussionRow < view.end
                                 ? view.doc.offset(view.discussionRow) - view.firstOffset : -1
    readonly property int roomHeight: view.inlay ? Math.max(0, Math.min(view.discussionHeight,
            Math.round(scroll.height * 0.7))) + 2 * Theme.spMd : 0
    property int spacedAt: -1
    property int spacedHeight: 0
    function virtualY(row) {
        return row * view.pitch + (view.inlay && row > view.discussionRow ? view.roomHeight : 0);
    }
    function virtualRow(y) {
        const pos = Math.max(0, y - Theme.spSm);
        const edge = (view.discussionRow + 1) * view.pitch;
        const before = !view.inlay || pos < edge;
        if (!before && pos < edge + view.roomHeight) return view.discussionRow;
        return Math.max(0, Math.min(view.doc.length - 1,
                Math.floor((pos - (before ? 0 : view.roomHeight)) / view.pitch)));
    }
    function setRoom(at, height) {
        if (at !== view.spacedAt && view.spacedAt >= 0 && view.spacedAt <= code.length)
            ReviewIndex.spaceAfter(code.textDocument, view.spacedAt, 0);
        if (at >= 0) ReviewIndex.spaceAfter(code.textDocument, at, height);
        view.spacedAt = at;
        view.spacedHeight = at < 0 ? 0 : height;
    }
    function reserveRoom() {
        if (view.installing) return;
        const at = view.roomAt;
        const height = at < 0 ? 0 : view.roomHeight;
        if (at === view.spacedAt && height === view.spacedHeight) return;
        const savedY = scroll.contentY;
        const first = at !== view.spacedAt;
        const growing = height > view.spacedHeight && lineContext.y >= savedY
                        && lineContext.y < savedY + scroll.height;
        view.installing = true;
        view.setRoom(at, height);
        view.installing = false;
        view.scrollTo(savedY);
        if ((first || growing) && at >= 0) Qt.callLater(view.revealDiscussion);
    }
    function revealDiscussion() {
        if (!view.inlay) return;
        if (view.windowed && view.roomAt < 0) view.ensureRow(view.discussionRow);
        if (view.roomAt < 0) return;
        if (view.spacedAt !== view.roomAt) view.reserveRoom();
        const top = code.y + code.positionToRectangle(view.roomAt).y;
        const bottom = lineContext.y + lineContext.height + Theme.spMd;
        if (top < scroll.contentY || bottom > scroll.contentY + scroll.height)
            view.scrollTo(Math.max(top - Math.floor(scroll.height * 0.22), bottom - scroll.height));
    }
    onRoomAtChanged: Qt.callLater(reserveRoom)
    onRoomHeightChanged: Qt.callLater(reserveRoom)

    function applyPatch() {
        if (view.spacedAt >= 0 && (view.installed !== view.doc || !view.doc.length)) {
            ReviewIndex.spaceAfter(code.textDocument, view.spacedAt, 0);
            view.spacedAt = -1;
            view.spacedHeight = 0;
        }
        if (!view.doc.length) {
            view.installed = null;
            view.begin = 0;
            view.end = 0;
            if (code.length) code.text = "";
            return;
        }
        if (!view.visible || view.loading || view.installed === view.doc) return;
        view.installing = true;
        const name = view.path.split("/").pop() || "";
        const language = name.slice(name.lastIndexOf(".") + 1);
        // Set the language while the document is empty. Qt would otherwise
        // lay out every old line again on the way to a different file.
        if (syntax.language !== language) {
            if (code.length) code.text = "";
            syntax.language = language;
        }
        const place = view.returnPlace;
        view.returnPlace = null;
        view.farAnchor = -1;
        view.farCursor = -1;
        view.focusChange = -1;
        view.wideLine = 0;
        view.begin = 0;
        view.end = 0;
        view.paintAround(place ? place.row : 0, true);
        view.installed = view.doc;
        view.installing = false;
        view.restorePlace(place);
        if (view.inlay) Qt.callLater(view.reserveRoom);
    }
    function paintAround(row, force) {
        const size = view.doc.length;
        const at = Math.max(0, Math.min(row, size - 1));
        const first = view.windowed ? Math.max(0, Math.min(size - 3 * view.block,
                                      (Math.floor(at / view.block) - 1) * view.block)) : 0;
        const last = view.windowed ? Math.min(size, first + 3 * view.block) : size;
        if (!force && first === view.begin && last === view.end) return;
        const wasInstalling = view.installing;
        view.installing = true;
        const savedX = scroll.contentX;
        const savedY = scroll.contentY;
        const cursor = force ? view.doc.offset(at) : view.firstOffset + code.cursorPosition;
        if (!force && view.farAnchor < 0 && code.selectionStart !== code.selectionEnd) {
            view.farAnchor = view.firstOffset + (code.cursorPosition === code.selectionStart ? code.selectionEnd : code.selectionStart);
            view.farCursor = cursor;
        }
        // Clear any local margin before replacing the slice, including
        // repeated text where the editor might skip a no-op assignment.
        if (view.spacedAt >= 0) view.setRoom(-1, 0);
        view.begin = first;
        view.end = last;
        code.text = view.windowed ? view.doc.slice(first, last) : view.doc.code;
        if (view.roomAt >= 0) view.setRoom(view.roomAt, view.roomHeight);
        const local = pos => Math.max(0, Math.min(code.length, pos - view.firstOffset));
        if (view.farAnchor >= 0) code.select(local(view.farAnchor), local(view.farCursor));
        else code.cursorPosition = local(cursor);
        if (!force) {
            scroll.contentY = savedY;
            scroll.contentX = Math.min(savedX, Math.max(0, scroll.contentWidth - scroll.width));
        }
        view.installing = wasInstalling;
    }
    function followScroll() {
        if (!view.windowed || !view.ready || !view.visible || view.installing) return;
        const first = view.virtualRow(scroll.contentY);
        const guard = Math.round(view.block / 3);
        if ((view.begin && first < view.begin + guard) ||
            (view.end < view.doc.length && first + Math.ceil(scroll.height / view.pitch) >= view.end - guard)) {
            view.paintAround(first, false);
        }
    }
    function ensureRow(index) {
        if (!view.windowed || index < 0 || !view.ready) return;
        const guard = Math.ceil(scroll.height / view.pitch);
        if ((view.begin && index < view.begin + guard) || (view.end < view.doc.length && index >= view.end - guard))
            view.paintAround(index, false);
    }
    function cutSelection() {
        if (view.installing) return;
        view.farAnchor = -1;
        view.farCursor = -1;
    }
    function copyDocument() { AppController.copyToClipboard(view.doc.code); }
    function copySelection() {
        if (view.farAnchor < 0) { code.copy(); return; }
        AppController.copyToClipboard(view.doc.code.substring(Math.min(view.farAnchor, view.farCursor),
                                                              Math.max(view.farAnchor, view.farCursor)));
    }
    function selectDocument() {
        view.installing = true;
        view.farAnchor = 0;
        view.farCursor = view.doc.chars;
        code.selectAll();
        view.installing = false;
    }
    function boundary(event) {
        if (!view.windowed) return false;
        const endKey = event.matches(StandardKey.MoveToEndOfDocument) || event.matches(StandardKey.SelectEndOfDocument);
        const firstKey = event.matches(StandardKey.MoveToStartOfDocument) || event.matches(StandardKey.SelectStartOfDocument);
        if (!endKey && !firstKey) return false;
        const extend = !!(event.modifiers & Qt.ShiftModifier);
        const anchor = view.farAnchor >= 0 ? view.farAnchor : view.firstOffset +
            (code.cursorPosition === code.selectionStart ? code.selectionEnd : code.selectionStart);
        view.cutSelection();
        view.installing = true;
        if (extend) {
            view.farAnchor = anchor;
            view.farCursor = endKey ? view.doc.chars : 0;
        }
        view.ensureRow(endKey ? view.doc.length - 1 : 0);
        const pos = endKey ? code.length : 0;
        if (extend) code.select(Math.max(0, Math.min(code.length, anchor - view.firstOffset)), pos);
        else code.cursorPosition = pos;
        view.installing = false;
        view.scrollTo(endKey ? scroll.contentHeight : 0);
        scroll.contentX = 0;
        return true;
    }
    onDocChanged: Qt.callLater(applyPatch)
    onLoadingChanged: if (!loading) Qt.callLater(applyPatch)
    Component.onCompleted: Qt.callLater(applyPatch)
    readonly property bool ready: !view.loading && view.installed === view.doc && view.doc.length > 0
    readonly property real naturalHeight: (header.visible ? header.implicitHeight + view.spacing : 0)
                                        + (partialNotice.visible ? partialNotice.implicitHeight + view.spacing : 0)
                                         + (view.ready ? scroll.contentHeight : Theme.px(72))
    readonly property bool finding: finder.opened
    readonly property real offset: scroll.contentY - scroll.originY
    readonly property int cursorRow: view.doc.lineAt(view.firstOffset + code.cursorPosition)
    function rowAt(y) {
        // Switching virtual blocks may change every offset without
        // changing their height. Re-evaluate the gutter after code.text
        // has been installed, not halfway through updating firstOffset.
        if (!view.ready || !view.visible || view.installing || !code.contentHeight) return 0;
        if (view.windowed && view.inlay) return view.virtualRow(y);
        return Math.max(0, view.doc.lineAt(view.firstOffset + code.positionAt(0, Math.max(0, y - code.y))));
    }
    readonly property int firstRow: Math.max(view.begin, view.rowAt(scroll.contentY) - 1)
    readonly property int hoverRow: hover.hovered
        ? view.rowAt(hover.point.position.y + scroll.contentY - scroll.y) : -1
    readonly property int numberWidth: Math.max(Theme.px(24), Math.ceil(metrics.advanceWidth) + Theme.spSm)
    readonly property int rail: 2 * view.numberWidth + Theme.px(42)
    readonly property int currentChange: {
        if (!view.ready || !view.doc.changeCount) return -1;
        const at = view.rowAt(scroll.contentY + scroll.height / 3);
        if (view.focusChange >= 0 && view.focusChange < view.doc.changeCount) {
            const row = view.doc.changeRow(view.focusChange);
            if (row >= view.firstRow && row <= view.rowAt(scroll.contentY + scroll.height)) return view.focusChange;
        }
        return Math.max(0, view.doc.changeAt(at));
    }
    function stepChange(direction) {
        if (!view.ready || view.doc.changeCount < 2) return;
        const next = (view.currentChange + direction + view.doc.changeCount) % view.doc.changeCount;
        if (finder.opened) finder.dismiss();
        view.focusChange = next;
        view.center(view.doc.changeRow(next));
        view.focusCode();
    }
    function scrollTo(y) {
        scroll.contentY = scroll.originY + Math.max(0, Math.min(y, scroll.contentHeight - scroll.height));
    }
    function place() {
        if (!view.ready || !view.visible || view.installing) return null;
        // A saved place is always in the original code, never pixels inside
        // a temporary discussion. Reopen at its source line in that case.
        const inDiscussion = lineContext.visible && scroll.contentY >= lineContext.y - Theme.spMd
                && scroll.contentY < lineContext.y + lineContext.height + Theme.spMd;
        const row = inDiscussion ? view.discussionRow : view.rowAt(scroll.contentY);
        const top = code.y + code.positionToRectangle(view.doc.offset(row) - view.firstOffset).y;
        return {row:row, delta:inDiscussion ? 0 : scroll.contentY - top, cursor:view.firstOffset + code.cursorPosition, x:scroll.contentX};
    }
    function restoreScroll(place) {
        if (!view.ready || !place || place.row >= view.doc.length) return;
        view.ensureRow(place.row);
        view.scrollTo(code.y + code.positionToRectangle(view.doc.offset(place.row) - view.firstOffset).y + place.delta);
    }
    function restorePlace(place) {
        if (!view.ready) { view.returnPlace = place; return; }
        if (!place || place.row >= view.doc.length) { view.reset(); return; }
        view.installing = true;
        view.ensureRow(place.row);
        code.cursorPosition = Math.max(0, Math.min(code.length, place.cursor - view.firstOffset));
        view.scrollTo(code.y + code.positionToRectangle(view.doc.offset(place.row) - view.firstOffset).y + place.delta);
        scroll.contentX = Math.min(place.x, Math.max(0, scroll.contentWidth - scroll.width));
        view.installing = false;
    }
    function center(index) {
        if (!view.ready) view.applyPatch();
        if (!view.ready || index < 0 || index >= view.doc.length) return;
        view.cutSelection();
        view.ensureRow(index);
        code.cursorPosition = Math.min(code.length, view.doc.offset(index) - view.firstOffset);
        scroll.contentX = 0;
        view.scrollTo(code.y + code.positionToRectangle(code.cursorPosition).y - scroll.height / 3);
    }
    function focusCode() {
        if (!view.ready) view.applyPatch();
        if (view.ready) code.forceActiveFocus(Qt.TabFocusReason);
    }
    function search() {
        if (!view.ready) view.applyPatch();
        if (view.ready) finder.open();
    }
    function findAgain(delta) {
        if (!view.ready) view.applyPatch();
        if (view.ready) finder.repeat(delta);
    }
    function leaveSearch() { finder.close(); }
    function reset() {
        finder.dismiss();
        view.cutSelection();
        view.returnPlace = null;
        view.focusChange = -1;
        code.cursorPosition = 0;
        scroll.contentX = 0;
        view.scrollTo(0);
    }
    // Text selection + Enter (or + in the gutter) and Shift-click share
    // the same line address. A selection ending at column zero excludes
    // that last line, as it does when copying text in an editor.
    function selectedRange(index, extend, keyboard) {
        let low = index;
        let high = index;
        if (extend && view.selection.side) {
            const previous = view.doc.anchor(view.selection.side, view.selection.startLine || view.selection.line);
            if (previous < 0) return null;
            low = Math.min(index, previous);
            high = Math.max(index, previous);
        } else {
            const a = view.farAnchor >= 0 ? view.farAnchor : view.firstOffset + code.selectionStart;
            const b = view.farAnchor >= 0 ? view.farCursor : view.firstOffset + code.selectionEnd;
            if (a !== b) {
                const first = view.doc.lineAt(Math.min(a,b));
                const last = view.doc.lineAt(Math.max(a,b) - 1);
                if (keyboard || (index >= first && index <= last)) {
                    low = first;
                    high = last;
                }
            }
        }
        const end = view.doc.row(high);
        if (!end.side) return null;
        if (low === high) return end;
        const start = view.doc.row(low);
        if (start.side !== end.side || start.group !== end.group || !(start.line < end.line)) return null;
        return Object.assign({}, end, {startLine:start.line});
    }
    function commentAt(index, extend, keyboard) {
        if (!view.ready || view.busy) return;
        const row = view.selectedRange(index, extend, keyboard);
        if (row) view.comment(row);
        else AppController.showToast(I18n.t("review.rangeInvalid"));
    }
    function enter() {
        if (!view.ready) return;
        const selected = view.farAnchor >= 0 || code.selectionStart !== code.selectionEnd;
        const at = view.comments[view.cursorRow] || [];
        if (at.length && !selected) view.readLine(view.cursorRow);
        else if (selected || view.doc.row(view.cursorRow).side) view.commentAt(view.cursorRow, false, true);
    }
    // Enter and a click in the gutter use the same address. If two people
    // commented on a line, let the reader choose by author and content.
    function readLine(index) {
        const entries = view.comments[index] || [];
        if (entries.length === 1) {
            view.read(entries[0]);
        } else if (entries.length > 1 && index < view.doc.length) {
            const rect = code.positionToRectangle(view.doc.offset(index) - view.firstOffset);
            lineMenu.at = index;
            lineMenu.popup(scroll, Theme.spSm, Math.max(0, Math.min(scroll.height,
                           code.y + rect.y + rect.height - scroll.contentY)));
        }
    }
    AppMenu {
        id: lineMenu
        objectName: "review-line-threads"
        property int at: -1
        minWidth: Theme.px(282)
        Instantiator {
            model: lineMenu.at < 0 ? [] : view.comments[lineMenu.at] || []
            delegate: AppMenuItem {
                required property var modelData
                objectName: "review-line-topic-" + modelData.id
                readonly property var first: (modelData.notes || [])[0] || ({})
                text: first.displayName || first.author || "—"
                note: MdPlain.plain(first.body || "", 96)
                onTriggered: view.read(modelData)
            }
            onObjectAdded: (index, item) => lineMenu.insertItem(index, item)
            onObjectRemoved: (index, item) => lineMenu.removeItem(item)
        }
    }
    onCommentsChanged: if (lineMenu.visible) lineMenu.close()
    onPathChanged: {
        pathSaved.stop();
        reset();
        view.installed = null;
        Qt.callLater(applyPatch);
    }
    onVisibleChanged: { if (!visible) finder.dismiss(); else Qt.callLater(applyPatch); }
    TextMetrics {
        id: metrics
        font: code.font
        text: String(view.doc.highest)
    }

    RowLayout {
        id: header
        // Lay out the toolbar before the deferred text install. Otherwise the
        // search target jumps from the path's implicit width to the far edge
        // in the first frame and a click there can land on the wrong control.
        visible: (view.showPath || view.doc.changeCount > 1 || view.windowed) && !view.loading && view.doc.length > 0
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "review-patch-path"
            id: filePath
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: !view.showPath ? "" : pathSaved.running ? I18n.t("review.copied")
                    : view.showFilename ? view.path.slice(view.path.lastIndexOf("/") + 1) : view.path
            textFormat: Text.PlainText
            elide: Text.ElideMiddle
            font.family: Theme.fontUi
            font.pixelSize: header.width > Theme.px(500) ? Theme.fsMd : Theme.fsSm
            font.weight: Theme.fwHeading
            color: copyPath.hovered || pathSaved.running ? Theme.link : Theme.textStrong
            Timer { id: pathSaved; interval: 1100 }
            ClickArea {
                id: copyPath
                enabled: view.showPath
                label: I18n.t("review.copyPath")
                tip: view.path + "\n" + label
                onActivated: {
                    AppController.copyToClipboard(view.path);
                    pathSaved.restart();
                }
            }
        }
        Text {
            visible: view.doc.added > 0
            text: "+" + view.doc.added
            color: Theme.success
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
        }
        Text {
            visible: view.doc.removed > 0
            text: "−" + view.doc.removed
            color: Theme.danger
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
        }
        RowLayout {
            visible: view.doc.changeCount > 1
            spacing: Theme.sp2xs
            IconButton {
                objectName: "review-previous-change"
                glyph: "↑"
                label: I18n.t("review.prevChange") + "  " + AppController.keyText("Shift+F7")
                restColor: "transparent"
                onActivated: view.stepChange(-1)
            }
            Text {
                objectName: "review-change-count"
                text: Math.max(1, view.currentChange + 1) + " / " + view.doc.changeCount
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            IconButton {
                objectName: "review-next-change"
                glyph: "↓"
                label: I18n.t("review.nextChange") + "  F7"
                restColor: "transparent"
                onActivated: view.stepChange(1)
            }
        }
        PillButton {
            objectName: "review-mark-single"
            visible: view.showMark
            enabled: !view.busy
            small: true
            selected: view.marked
            text: (view.marked ? "✓" : "○") + (header.width >= Theme.px(635)
                     ? " " + I18n.t(view.marked ? "review.fileSeen" : "review.filePending") : "")
            Accessible.name: actionHint
            actionHint: I18n.t(view.marked ? "review.unmark" : "review.mark")
            leftPadding: Theme.spSm
            rightPadding: leftPadding
            onClicked: view.mark()
        }
        Item {
            implicitWidth: Theme.px(28)
            implicitHeight: implicitWidth
            Icon {
                anchors.centerIn: parent
                name: "search"
                color: searchButton.hovered || view.finding ? Theme.text : Theme.textMuted
                size: Theme.px(15)
            }
            ClickArea {
                id: searchButton
                objectName: "review-find-code"
                label: I18n.t("review.findCode") + (Qt.platform.os === "osx" ? "  ⌘F" : "  Ctrl+F")
                onActivated: view.search()
            }
        }
    }

    Text {
        id: partialNotice
        objectName: "review-patch-partial"
        Layout.fillWidth: true
        visible: view.partial && view.doc.length > 0 && !view.loading
        text: I18n.t("review.rangePartial")
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.warning
        wrapMode: Text.Wrap
    }

    Rectangle {
        id: sheet
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        radius: Theme.radiusMd
        color: Theme.codeBg
        border.color: code.activeFocus ? Theme.focusRing : Theme.border
        clip: true
        Column {
            anchors.centerIn: parent
            width: Math.max(1, sheet.width - 2 * Theme.spLg)
            spacing: Theme.spSm
            visible: view.loading || (!view.lines.length && (!view.failed || !!view.emptyReason))
            Text {
                objectName: "review-patch-unavailable"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: view.loading ? I18n.t("review.loading") : view.emptyReason || I18n.t("review.noDiff")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            PillButton {
                objectName: "review-fetch-patch"
                anchors.horizontalCenter: parent.horizontalCenter
                visible: !view.loading && view.canExpand
                enabled: !view.busy
                text: I18n.t("review.fetchPatch")
                actionHint: I18n.t("review.fetchHint")
                onClicked: view.expand()
            }
        }
        HoverHandler { id: hover }
        Flickable {
            id: scroll
            objectName: "review-diff"
            visible: view.ready
            anchors.fill: parent
            anchors.margins: Theme.spXs
            anchors.topMargin: finder.opened ? finder.height + Theme.spLg : Theme.spXs
            clip: true
            contentWidth: view.windowed ? Math.max(width, code.x + code.width + Theme.spMd) : width
            contentHeight: view.windowed ? view.virtualY(view.doc.length) + 2 * Theme.spSm
                                         : Math.max(code.implicitHeight + 2 * code.y,
                                             view.inlay ? lineContext.y + lineContext.height + Theme.spMd : 0)
            onContentYChanged: view.followScroll()
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: view.windowed ? Flickable.AutoFlickIfNeeded : Flickable.VerticalFlick
            QQC.ScrollBar.vertical: ThinScrollBar {}
            QQC.ScrollBar.horizontal: ThinScrollBar {}
            SelectableText {
                id: code
                objectName: "review-code"
                x: Math.min(scroll.width / 2, view.rail)
                y: Theme.spSm + (view.windowed ? view.virtualY(view.begin) : 0)
                // The first layout pass can be narrower than the gutter.
                // Do not lay out the entire patch one character per line.
                width: Math.max(Theme.px(140), scroll.width - x - Theme.spMd, view.windowed ? view.wideLine : 0)
                // Remember the widest line encountered in this file. Binding
                // width to implicitWidth here feeds the old wrap layout back
                // into itself while switching from a small file to a big one.
                function measureWidth() {
                    if (view.windowed && contentWidth > view.wideLine) view.wideLine = Math.ceil(contentWidth);
                }
                onContentWidthChanged: if (view.windowed) Qt.callLater(measureWidth)
                textFormat: TextEdit.PlainText
                wrapMode: view.windowed ? TextEdit.NoWrap : TextEdit.WrapAnywhere
                documentActions: view.windowed ? view : null
                onSelectionStartChanged: view.cutSelection()
                onSelectionEndChanged: view.cutSelection()
                font.family: Theme.fontMono
                font.pixelSize: sheet.width >= Theme.px(670) ? Theme.fsMd : Theme.fsSm
                color: Theme.code
                persistentSelection: true
                selectionColor: Theme.segmentSelected
                selectedTextColor: Theme.segmentSelectedText
                activeFocusOnTab: true
                Accessible.name: view.path
                onCursorRectangleChanged: {
                    if (view.installing || !activeFocus || !view.visible || !view.ready || scroll.height <= 0) return;
                    if (view.windowed && scroll.contentWidth > scroll.width) {
                        if (cursorRectangle.x < scroll.contentX)
                            scroll.contentX = Math.max(0, cursorRectangle.x - Theme.spMd);
                        else if (x + cursorRectangle.x > scroll.contentX + scroll.width - Theme.spMd)
                            scroll.contentX = Math.min(scroll.contentWidth - scroll.width,
                                                       x + cursorRectangle.x - scroll.width + Theme.spMd);
                    }
                    const top = y + cursorRectangle.y;
                    const bottom = top + cursorRectangle.height;
                    if (top < scroll.contentY) view.scrollTo(top - Theme.spSm);
                    else if (bottom > scroll.contentY + scroll.height)
                        view.scrollTo(bottom - scroll.height + Theme.spSm);
                }
                Keys.onPressed: event => {
                    if (view.windowed && event.matches(StandardKey.SelectAll)) {
                        view.selectDocument();
                        event.accepted = true;
                    } else if (view.windowed && event.matches(StandardKey.Copy) && view.farAnchor >= 0) {
                        view.copySelection();
                        event.accepted = true;
                    } else if (view.boundary(event)) event.accepted = true;
                    else if (DesktopKeys.pageByKey(scroll, event, code)) return;
                    else if (event.matches(StandardKey.Find)) {
                        view.search();
                        event.accepted = true;
                    } else if (event.modifiers === Qt.NoModifier && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                        if (!event.isAutoRepeat) view.enter();
                        event.accepted = true;
                    } else if (event.modifiers === Qt.NoModifier && (event.key === Qt.Key_BracketLeft || event.key === Qt.Key_BracketRight)) {
                        view.nextFile(event.key === Qt.Key_BracketLeft ? -1 : 1);
                        event.accepted = true;
                    } else DesktopKeys.atEdge(code, event);
                }
                CodeHighlighter {
                    target: code.textDocument // qmllint disable missing-type
                    id: syntax
                    palette: Theme.codePalette
                    // Pan in coarse steps within the highlighter's overscan.
                    // All wrapped lines keep their complete set of formats.
                    unwrappedViewport: view.windowed
                            ? Qt.rect(Math.floor(Math.max(0, scroll.contentX) / 256) * 256, 0,
                                      Math.max(1, scroll.width) + 256, 1)
                            : Qt.rect(0,0,0,0)
                }
            }
            Item {
                id: lineContext
                objectName: "review-inlay"
                visible: view.inlay && view.roomAt >= 0 && view.spacedAt === view.roomAt
                z: 2
                readonly property int inset: scroll.width >= Theme.px(580) ? code.x - Theme.spLg : Theme.spMd
                x: scroll.contentX + inset
                // The end of the last wrapped line is the anchor. An end of
                // file without a newline still has a discussion below it.
                readonly property rect lastLine: view.roomAt >= 0 && code.contentHeight && code.width
                        ? code.positionToRectangle(view.discussionRow + 1 < view.doc.length
                            ? Math.min(code.length, Math.max(view.roomAt, view.doc.offset(view.discussionRow + 1)
                                       - view.firstOffset - 1)) : code.length)
                        : Qt.rect(0, 0, 0, 0)
                y: code.y + lastLine.y + lastLine.height + Theme.spMd
                width: Math.max(0, scroll.width - inset - Theme.spMd)
                height: Math.max(0, view.roomHeight - 2 * Theme.spMd)
            }
            // The editor chooses the line breaks (including long code, tabs
            // and mixed scripts). Reuse those same rectangles for the gutter.
            Repeater {
                model: view.ready && view.visible ? Math.min(view.lines.length, Math.ceil(Math.max(0, scroll.height) / Math.max(1, Theme.fsSm)) + 6) : 0
                delegate: Rectangle {
                    id: strip
                    required property int index
                    readonly property int at: view.firstRow + index
                    readonly property var line: view.doc.row(at)
                    readonly property var threads: view.comments[at] || []
                    readonly property bool marked: view.anchorRow === at || (!!view.selection.side
                            && view.selection.side === line.side && line.line <= view.selection.line
                            && line.line >= (view.selection.startLine || view.selection.line))
                    readonly property bool current: view.cursorRow === at && code.activeFocus
                    readonly property bool hot: view.hoverRow === at || onLine.hovered || go.hovered
                    readonly property bool hasNote: threads.length > 0
                    readonly property bool changed: !!line.side
                    readonly property bool removed: line.side === "LEFT"
                    readonly property bool hunk: !line.oldNumber && !line.newNumber && !!line.text
                    readonly property color ink: removed ? Theme.danger : Theme.success
                    readonly property int pos: view.doc.offset(at) - view.firstOffset
                    readonly property int after: view.doc.offset(at + 1) - view.firstOffset
                    readonly property rect start: !view.installing && code.contentHeight && at < view.end && pos >= 0 && pos <= code.length
                                ? code.positionToRectangle(pos) : Qt.rect(0,0,0,0)
                    readonly property real endY: !view.installing && code.contentHeight && at + 1 < view.end && after >= 0 && after <= code.length
                                ? code.positionToRectangle(after).y : code.contentHeight
                    x: scroll.contentX
                    z: scroll.contentX > 0 ? 1 : -1
                    width: scroll.width
                    y: code.y + start.y
                    height: Math.max(0, (view.inlay && at === view.discussionRow
                            ? lineContext.lastLine.y + lineContext.lastLine.height : endY) - start.y)
                    visible: at < view.end && at >= view.begin && height > 0
                    color: marked ? Theme.withAlpha(Theme.accent, 0.24)
                         : changed ? Theme.withAlpha(ink, hot || current ? 0.18 : 0.10)
                         : hunk || current ? Theme.withAlpha(Theme.accent, 0.08) : "transparent"
                    Rectangle {
                        visible: scroll.contentX > 0
                        width: code.x
                        height: parent.height
                        color: Qt.tint(Theme.codeBg, strip.color)
                    }
                    Rectangle {
                        width: Theme.px(3)
                        height: parent.height
                        color: strip.marked ? Theme.accent : strip.changed ? strip.ink : "transparent"
                    }
                    Item {
                        id: annotation
                        x: Theme.px(3)
                        width: Theme.px(21)
                        height: strip.start.height
                        visible: strip.hasNote
                        Icon {
                            name: "message"
                            size: Math.max(1, Math.min(Theme.px(14), annotation.height - 1))
                            anchors.centerIn: parent
                            color: go.hovered ? Theme.text : Theme.accentStrong
                        }
                        ClickArea {
                            id: go
                            objectName: "review-line-thread-" + strip.at
                            minTarget: 1
                            activeFocusOnTab: false
                            enabled: strip.hasNote
                            label: I18n.t("review.openThread")
                            onActivated: view.readLine(strip.at)
                        }
                    }
                    Item {
                        x: annotation.x + annotation.width
                        width: Math.max(1, code.x - x)
                        height: strip.start.height
                        Text {
                            width: view.numberWidth
                            horizontalAlignment: Text.AlignRight
                            text: strip.line.oldNumber || ""
                            font: code.font
                            color: Theme.textMuted
                        }
                        Text {
                            x: view.numberWidth
                            width: view.numberWidth
                            horizontalAlignment: Text.AlignRight
                            text: strip.line.newNumber || ""
                            font: code.font
                            color: Theme.textMuted
                        }
                        Rectangle {
                            id: marker
                            x: 2 * view.numberWidth + Theme.sp2xs
                            width: Math.max(1, parent.width - x - Theme.sp2xs)
                            height: parent.height
                            radius: Theme.radiusSm
                            visible: strip.changed
                            color: (strip.hot || strip.current) && !view.busy ? Theme.accent : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: !view.busy && (strip.hot || strip.current) ? "+" : strip.removed ? "−" : "+"
                                color: !view.busy && (strip.hot || strip.current) ? Theme.textOnAccent : strip.ink
                                font: code.font
                            }
                        }
                        ClickArea {
                            id: onLine
                            objectName: "review-add-comment-" + strip.at
                            minTarget: 1
                            activeFocusOnTab: false
                            enabled: strip.changed && !view.busy
                            label: I18n.t(view.canComment ? "review.lineAt" : "review.draftAtLine") + " " + strip.line.line
                            tip: label + " · " + I18n.t("review.rangeTip")
                            onActivated: view.commentAt(strip.at, !!(clickModifiers & Qt.ShiftModifier), false)
                        }
                    }
                }
            }
        }
        NoteFindBar {
            id: finder
            objectName: "review-code-find"
            editor: code
            flickable: scroll
            externalSearch: view.windowed
            windowStart: view.firstOffset
            documentLength: view.doc.chars
            leftInset: code.x
            onEnsureMatch: pos => view.ensureRow(view.doc.lineAt(pos))
            onSearchRequested: (query, sensitive, anchor, ordinal) => {
                finder.present(AppController.findTextWindow(view.doc.code, query, sensitive, anchor, ordinal));
            }
            placeholder: I18n.t("review.findCode")
            maxWidth: Math.max(1, sheet.width - 2 * Theme.spMd)
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Theme.spXs
        }
    }
}
