pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "KeyRules.js" as KeyRules

// The keyboard cheat sheet (APP-272, sheet X-Keys / N-Keys): "?" or Ctrl+/
// anywhere. Every key of the catalogue by area, in columns, with a search
// by action or by key. Editing opens Settings. Both views use AppController.shortcuts,
// so a rebinding changes them here, in the menus and in the hints alike.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "key-cheat-sheet"
    modal: true
    focus: true
    closePolicy: Popup.CloseOnPressOutside | (query.length ? 0 : Popup.CloseOnEscape)
    anchors.centerIn: Overlay.overlay
    width: Math.min(Overlay.overlay ? Overlay.overlay.width - 2 * Theme.sp2xl : Theme.px(1400), Theme.px(1400))
    height: Math.min(Overlay.overlay ? Overlay.overlay.height - 2 * Theme.spXl : Theme.px(960), Theme.px(960))
    readonly property bool compact: height < Theme.px(640) || width < Theme.px(830)
    padding: 0
    Overlay.modal: ModalScrim {}
    background: ModalSurface {}

    // The full editor lives in Settings.
    signal editRequested()

    property alias query: search.text
    function dismissTop() {
        if (query.length) {
            search.clear();
            search.forceActiveFocus(Qt.TabFocusReason);
        } else close();
        return true;
    }

    // The sheet's areas and rows. A row names its catalogue ids; its keys are
    // read from the catalogue each time. `label` is an I18n key; without one
    // the row is called what the catalogue calls its first id. `range` writes
    // a run of keys as "1…4".
    // The sheet's areas and rows, in X-Keys order. `col` is the column the
    // area stands in (four columns, read top to bottom).
    readonly property var groups: [
        { id: "move", col: 0, rows: [
            { label: "keys.row.upDown", ids: ["board.cursorDown", "board.cursorUp"] },
            { label: "keys.row.leftRight", ids: ["board.cursorLeft", "board.cursorRight"] },
            { label: "keys.row.firstLast", ids: ["cursor.first", "cursor.last"] },
            { label: "keys.row.halfPage", ids: ["cursor.pageDown", "cursor.pageUp"] },
            { label: "keys.row.period", ids: ["cal.prev", "cal.next", "cal.prev.alt", "cal.next.alt"] },
            { label: "keys.row.today", ids: ["cal.today.alt", "cal.today"] },
            { label: "keys.row.jumps", ids: ["nav.back", "nav.forward"] },
            { label: "keys.row.regionNext", ids: ["region.next"] }
        ] },
        { id: "go", col: 1, rows: [
            { label: "keys.row.goToday", ids: ["section.today.alt", "section.today"] },
            { label: "keys.row.goBoard", ids: ["view.board"] },
            { label: "keys.row.goList", ids: ["view.timeline"] },
            { label: "keys.row.goKnowledge", ids: ["section.knowledge.alt", "section.knowledge"] },
            { label: "keys.row.goCalendar", ids: ["view.calendar", "section.calendar"] },
            { label: "keys.row.goDocs", ids: ["view.docs.alt", "view.docs"] },
            { label: "keys.row.goView", range: true, ids: ["savedView.1.alt", "savedView.2.alt", "savedView.3.alt",
                "savedView.4.alt", "savedView.5.alt", "savedView.6.alt", "savedView.7.alt", "savedView.8.alt",
                "savedView.9.alt"] },
            { label: "keys.row.goTracker", ids: ["task.openExternal"] }
        ] },
        { id: "task", col: 2, rows: [
            { label: "keys.row.open", ids: ["board.open"] },
            { label: "keys.row.done", note: "keys.row.done.note", ids: ["task.done"] },
            { label: "keys.row.newBelowAbove", ids: ["task.newBelow", "task.newAbove"] },
            { label: "keys.row.rename", ids: ["task.rename", "notes.rename"] },
            { label: "keys.row.schedule", ids: ["task.schedule"] },
            { label: "keys.row.due", ids: ["task.due"] },
            { label: "keys.row.priority", range: true, ids: ["task.priority0", "task.priority1", "task.priority2", "task.priority3"] },
            { label: "keys.row.timer", ids: ["task.timer"] },
            { label: "keys.row.pingReviewers", ids: ["task.pingReviewers"] },
            { label: "keys.row.ci", ids: ["board.ciPopover"] },
            { label: "keys.row.estimate", note: "keys.row.estimate.note", ids: ["task.estimate"] },
            { label: "keys.row.archive", ids: ["board.archive"] },
            { label: "keys.row.menu", ids: ["board.cardMenu"] },
            { label: "keys.row.delete", ids: ["selection.deleteSel"] },
            // The note or page the Knowledge list is on, and a document's block.
            { label: "keys.row.deleteNote", ids: ["notes.delete", "notes.delete.alt"] },
            { label: "keys.row.deleteBlock", ids: ["editor.deleteBlock"] },
            // The editor's own key, not a catalogue action (it cannot be
            // rebound): ticking a checklist item was in no hint (PERSONA-8).
            { label: "keys.row.toggleItem", ids: [], fixed: "Ctrl+Return" }
        ] },
        { id: "moveTask", col: 3, rows: [
            { label: "keys.row.moveColumn", words: "keys.words.moveColumn", ids: ["board.moveLeft", "board.moveRight"] },
            { label: "keys.row.moveUpDown", words: "keys.words.moveUpDown", ids: ["board.moveDown", "board.moveUp"] },
            { label: "keys.row.blockLength", ids: ["cal.longer", "cal.shorter"] },
            { label: "keys.row.columnMove", ids: ["board.columnLeft", "board.columnRight"] },
            { label: "keys.row.moveProfile", ids: ["task.moveProfile"] }
        ] },
        { id: "copy", col: 0, rows: [
            { label: "keys.row.copyId", ids: ["task.copyId"] },
            { label: "keys.row.copyBranch", ids: ["task.copyBranch"] },
            { label: "keys.row.copyLink", ids: ["task.copyLink"] },
            { label: "keys.row.createBranch", ids: ["task.createBranch"] }
        ] },
        { id: "select", col: 1, rows: [
            { label: "keys.row.select", ids: ["selection.toggle", "board.toggleSelect"] },
            { label: "keys.row.range", ids: ["selection.range"] },
            { label: "keys.row.selectAll", ids: ["selection.selectAll"] },
            { label: "keys.row.clear", ids: ["selection.clearSel"] }
        ] },
        { id: "view", col: 2, rows: [
            { label: "keys.row.zoom", ids: ["cal.zoomDay", "view.week", "view.month"] },
            { label: "keys.row.fold", ids: ["board.collapseColumn"] },
            { label: "keys.row.sidebar", ids: ["rail.toggle"] }
        ] },
        { id: "find", col: 3, rows: [
            { label: "keys.row.filter", ids: ["search.focus.alt"] },
            { label: "keys.row.command", ids: ["palette.commands"] },
            { label: "keys.row.commandLine", ids: ["palette.open"] },
            { label: "keys.row.newTask", ids: ["task.new"] },
            { label: "keys.row.anywhere", ids: ["quick-capture"] },
            // One row for undo, every key it has: u and Ctrl Z sat in two groups (A4-26).
            { label: "keys.row.undoRedo", ids: ["undo.alt", "undo", "redo.alt", "redo"] },
            { label: "keys.row.goSettings", ids: ["view.settings"] }
        ] }
    ]
    // What the old keys do now (APP-281 A4).
    readonly property var changedRows: [
        { label: "keys.changed.views", was: I18n.t("keys.changed.views.was").arg(AppController.keyText("Ctrl+1")),
          ids: ["view.board", "view.timeline", "view.calendar"] },
        { label: "keys.changed.tracker", was: I18n.t("keys.changed.tracker.was"), ids: ["task.openExternal"] },
        { label: "keys.changed.fold", was: I18n.t("keys.changed.fold.was"), ids: ["board.collapseColumn"] },
        { label: "keys.changed.today", was: I18n.t("keys.changed.today.was"), ids: ["cal.today"] },
        { label: "keys.changed.date", was: I18n.t("keys.changed.date.was"), ids: ["palette.commands"] }
    ]

    // The shortcut catalogue changes on remapping. A fresh snapshot drops
    // the old index, but only the first actual lookup builds it. Search and
    // rendering share one pass over the C++ list.
    readonly property var _catalog: ({ shortcuts: AppController.shortcuts })
    function _index() {
        const catalog = root._catalog;
        if (catalog.actions) return catalog;
        const shown = {};
        for (const g of root.groups)
            for (const r of g.rows)
                for (const id of r.ids) shown[id] = true;
        const actions = {};
        const other = [];
        for (const action of catalog.shortcuts) {
            actions[action.id] = action;
            if (!shown[action.id]) other.push({ ids: [action.id] });
        }
        catalog.actions = actions;
        catalog.otherRows = other;
        return catalog;
    }

    // Every id the sheet shows (a test compares it with the catalogue).
    function allIds() {
        const out = [];
        for (const g of root.groups) for (const r of g.rows) for (const id of r.ids) out.push(id);
        for (const r of root._index().otherRows) out.push(r.ids[0]);
        return out;
    }

    readonly property bool vim: AppController.keymapScheme === "vim"
    function groupTitle(id) {
        const own = "keys.group." + id + ".classic";
        return !root.vim && I18n.tLang("en", own) !== own ? I18n.t(own) : I18n.t("keys.group." + id);
    }
    function _seq(id) { return (root._index().actions[id] || {}).sequence || ""; }
    function _label(row) {
        if (row.label) return I18n.t(row.label);
        if (row.ids.length === 0) return "";
        return (root._index().actions[row.ids[0]] || {}).label || row.ids[0];
    }
    // The keys of a row as written beside it: each bound id, or a run.
    function keysOf(row) {
        if (row.fixed) return [AppController.keyText(row.fixed)];
        const keys = [];
        for (const id of row.ids) {
            const seq = root._seq(id);
            // One key bound twice (Del for both deletes in Classic) is written once.
            if (seq.length > 0 && keys.indexOf(AppController.keyText(seq)) < 0) keys.push(AppController.keyText(seq));
        }
        // A custom binding in the middle breaks a run, as does a removed
        // key. Only abbreviate consecutive digits with the same modifiers.
        if (row.range && keys.length > 2 && keys.length === row.ids.length) {
            const start = /^(.*)([0-9])$/.exec(keys[0]);
            if (start && keys.every((k, i) => k === start[1] + (Number(start[2]) + i)))
                return [keys[0] + "…" + keys[keys.length - 1].slice(-1)];
        }
        return keys;
    }
    // A row is found by its words, or by a key in either layout: "ctrl k"
    // and "л" (the K key of ЙЦУКЕН) both find the command line.
    function matches(row, q, filter = KeyRules.keyFilter(q)) {
        const query = String(q || "").trim().toLowerCase();
        if (query.length === 0) return true;
        if (root._label(row).toLowerCase().indexOf(query) >= 0) return true;
        if (row.label && I18n.tLang(I18n.lang === "ru" ? "en" : "ru", row.label).toLowerCase().includes(query)) return true;
        // The other words people look for it by, and what the catalogue
        // says the action does: "статус" found nothing (PERSONA-12).
        if (row.words && I18n.t(row.words).toLowerCase().indexOf(query) >= 0) return true;
        for (const id of row.ids)
            if (String(root._index().actions[id]?.description || "").toLowerCase().indexOf(query) >= 0) return true;
        const sequences = row.fixed ? [row.fixed] : row.ids.map(id => root._seq(id)).filter(Boolean);
        if (KeyRules.filterMatches(filter, sequences)) return true;
        const keys = root.keysOf(row).join("  ").toLowerCase();
        const variants = [query, KeyRules.latinOf(query), KeyRules.translit(query)];
        for (const v of variants)
            if (v.length > 0 && keys.indexOf(v) >= 0) return true;
        return false;
    }
    property bool _rowsRequested: false
    readonly property var _shownGroups: {
        if (!root._rowsRequested) return [];
        const q = search.text.trim();
        const filter = KeyRules.keyFilter(q);
        const out = root.groups.map(g => Object.assign({}, g));
        // What moved from 0.7 to the Vim keymap: news only on that keymap.
        if (root.vim) out.push({ id: "changed", col: 0, rows: root.changedRows });
        if (q.length > 0) out.push({ id: "other", col: 3, rows: root._index().otherRows });
        for (const group of out) {
            group.rows = group.rows.filter(r => (r.fixed || r.ids.some(id => root._seq(id)))
                                           && root.matches(r, q, filter));
        }
        return out;
    }

    // How far a key scrolls the sheet: ↓ ↑ a few lines, PgDn PgUp a page,
    // Ctrl D / Ctrl U half of one (the keymap's own half page); 0 = not a
    // scroll key. Ctrl D / U in the Russian layout too (В, Г).
    function scrollStep(key, mods) {
        const page = Math.max(Theme.px(48), flick.height - Theme.px(48));
        const ctrl = (mods & Qt.ControlModifier) !== 0;
        if (key === Qt.Key_Down && !ctrl) return Theme.px(64);
        if (key === Qt.Key_Up && !ctrl) return -Theme.px(64);
        if (key === Qt.Key_PageDown) return page;
        if (key === Qt.Key_PageUp) return -page;
        // The keymap's half page: Ctrl D / Ctrl U in Vim (PgDn / PgUp above
        // in Classic), read as the router reads it.
        if (AppController.keyMatches("cursor.pageDown", key, mods, "", 0)) return page / 2;
        if (AppController.keyMatches("cursor.pageUp", key, mods, "", 0)) return -page / 2;
        return 0;
    }
    function scrollBy(dy) {
        const max = Math.max(0, flick.contentHeight - flick.height);
        flick.contentY = Math.max(0, Math.min(max, flick.contentY + dy));
    }
    readonly property bool scrolls: flick.contentHeight > flick.height + 1

    onAboutToShow: {
        search.text = "";
        root._rowsRequested = true;
        flick.contentY = 0;
    }
    onOpened: search.forceActiveFocus()
    // Nothing on the sheet answers the search: a blank panel said nothing
    // (PERSONA-12).
    readonly property bool nothingFound: search.text.trim().length > 0
        && !root._shownGroups.some(g => g.rows.length > 0)

    // The key that opens the sheet closes it, as Ctrl+K does the palette;
    // the global keys stand down behind it (IDIOT-SHELL-15).
    Shortcut {
        sequence: root._rowsRequested ? root._seq("hotkeys.open") : ""
        context: Qt.WindowShortcut
        enabled: root.opened && String(sequence).length > 0
        onActivated: root.close()
    }

    contentItem: ColumnLayout {
        spacing: root.compact ? Theme.spSm : Theme.spLg
        Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root.dismissTop(); }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.sp2xl
            Layout.rightMargin: Theme.sp2xl
            Layout.topMargin: root.compact ? Theme.spLg : Theme.sp2xl
            spacing: root.compact ? Theme.spSm : Theme.spMd
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.t("keys.sheet.title")
                    color: Theme.text
                    font.family: Theme.fontDisplay
                    font.pixelSize: Theme.fsXl
                    font.weight: Theme.fwHeading
                    elide: Text.ElideRight
                }
                IconButton {
                    objectName: "hotkeys-close"
                    glyph: "×"
                    label: I18n.t("common.close")
                    restColor: "transparent"
                    onActivated: root.close()
                }
            }
            Text {
                Layout.fillWidth: true
                // The sheet wraps it at ~900px, not the panel's width (R4-082).
                Layout.maximumWidth: Theme.px(900)
                textFormat: Text.PlainText
                text: I18n.t(root.vim ? "keys.sheet.intro" : "keys.sheet.intro.classic")
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spLg
                TextField {
                    id: search
                    objectName: "key-sheet-search"
                    Layout.fillWidth: true
                    Layout.maximumWidth: Theme.px(420)
                    Accessible.name: placeholderText
                    placeholderText: I18n.t("keys.sheet.search")
                    font.family: Theme.fontUi
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    font.pixelSize: Theme.fsMd
                    selectByMouse: true
                    rightPadding: clearButton.visible ? clearButton.width + Theme.spSm : Theme.spMd
                    IconButton {
                        id: clearButton
                        objectName: "key-sheet-clear"
                        visible: search.text.length > 0
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spXs
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: "×"
                        label: I18n.t("settings.search.clear")
                        restColor: "transparent"
                        onActivated: root.dismissTop()
                    }
                    onTextChanged: flick.contentY = 0
                    background: FieldFrame {}
                    ContextMenu.menu: TextEditMenu { editor: search }
                    // The sheet is longer than a small window and the keyboard
                    // sits here: the keys scroll it, as the wheel does
                    // (F3-EYES-5).
                    // Keep the active keymap's half-page chords in the sheet
                    // even if the window or editor also registered the key.
                    Keys.onShortcutOverride: (e) => {
                        if (!inputMethodComposing && (e.key === Qt.Key_Escape || root.scrollStep(e.key, e.modifiers) !== 0)) e.accepted = true;
                    }
                    Keys.onPressed: (e) => {
                        if (inputMethodComposing) return;
                        if (e.key === Qt.Key_Escape) {
                            if (!e.isAutoRepeat) root.dismissTop();
                            e.accepted = true;
                            return;
                        }
                        const dy = root.scrollStep(e.key, e.modifiers);
                        if (dy === 0) return;
                        root.scrollBy(dy);
                        e.accepted = true;
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    visible: root.availableWidth > Theme.px(670)
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: I18n.t(root.vim ? "keys.sheet.searchHint" : "keys.sheet.searchHint.classic")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
        }

        Flickable {
            id: flick
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: Theme.sp2xl
            Layout.rightMargin: Theme.sp2xl
            clip: true
            contentWidth: width
            contentHeight: cols.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar { cue: true }

            Text {
                objectName: "key-sheet-nothing"
                visible: root.nothingFound
                width: flick.width
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                text: I18n.t("keys.sheet.nothing").arg(search.text.trim())
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }

            // Groups vary widely in height. Preserve their reading order
            // while filling the shortest column. Use the actual, wrapped
            // rows so localisation, key remaps and zoom cannot overlap.
            Item {
                id: cols
                width: Math.max(1, flick.width - Theme.spMd)
                readonly property int n: Math.max(1, Math.min(4, Math.floor((width + Theme.sp2xl) / Theme.px(290))))
                readonly property int cellWidth: Math.max(1, Math.floor((width - (n - 1) * Theme.sp2xl) / n))
                function arrange() {
                    const used = Array(n).fill(0);
                    for (let i = 0; i < sections.count; ++i) {
                        const section = sections.itemAt(i);
                        if (!section || !root._shownGroups[i]?.rows.length) continue;
                        const column = used.indexOf(Math.min(...used));
                        section.x = column * (cellWidth + Theme.sp2xl);
                        section.y = used[column];
                        used[column] += Math.ceil(section.implicitHeight) + Theme.sp2xl;
                    }
                    implicitHeight = Math.max(0, Math.max(...used) - Theme.sp2xl);
                }
                onWidthChanged: Qt.callLater(arrange)
                onNChanged: Qt.callLater(arrange)
                Repeater {
                    id: sections
                    model: root._shownGroups
                    onItemAdded: Qt.callLater(cols.arrange)
                    onItemRemoved: Qt.callLater(cols.arrange)
                    delegate: ColumnLayout {
                        id: group
                        required property var modelData
                        readonly property var shownRows: group.modelData.rows
                        objectName: "key-sheet-group-" + group.modelData.id
                        visible: group.shownRows.length > 0
                        width: cols.cellWidth
                        onImplicitHeightChanged: Qt.callLater(cols.arrange)
                        spacing: 0
                        Text {
                            Layout.bottomMargin: Theme.spSm
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            Accessible.role: Accessible.Heading
                            text: root.groupTitle(group.modelData.id)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsLg
                            font.weight: Theme.fwHeading
                        }
                        Repeater {
                            model: group.shownRows
                            delegate: Item {
                                id: row
                                required property var modelData
                                readonly property var keys: root.keysOf(row.modelData)
                                readonly property real naturalKeys: Math.ceil(keysMeasure.advanceWidth)
                                    + row.keys.length * (2 * Theme.spSm + Theme.spXs)
                                readonly property bool stacked: row.width - naturalKeys < Theme.px(125)
                                TextMetrics {
                                    id: keysMeasure
                                    text: row.keys.join("")
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                    font.weight: Theme.fwTitle
                                }
                                objectName: "key-sheet-row-" + (row.modelData.ids[0] || row.modelData.label)
                                Layout.fillWidth: true
                                implicitHeight: (row.stacked ? rowLabel.implicitHeight + keyRow.implicitHeight + Theme.spXs
                                                            : Math.max(rowLabel.implicitHeight, keyRow.implicitHeight)) + 2 * Theme.spXs
                                Text {
                                    id: rowLabel
                                    width: row.stacked ? row.width : Math.max(0, row.width - keyRow.width - Theme.spMd)
                                    y: row.stacked ? Theme.spXs : (row.height - height) / 2
                                    text: root._label(row.modelData)
                                          + (row.modelData.note ? "&nbsp;&nbsp;<font color=\"" + Theme.textDim + "\">" + I18n.t(row.modelData.note) + "</font>" : "")
                                          + (row.modelData.was ? "&nbsp; <font color=\"" + Theme.textDim + "\">"
                                                                 + row.modelData.was.replace(/ /g, "&nbsp;") + "</font>" : "")
                                    textFormat: Text.StyledText
                                    wrapMode: Text.Wrap
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                }
                                Flow {
                                    id: keyRow
                                    width: row.stacked ? row.width : row.naturalKeys
                                    x: row.stacked ? 0 : row.width - width + Theme.spXs
                                    y: row.stacked ? rowLabel.y + rowLabel.height + Theme.spXs : (row.height - height) / 2
                                    spacing: Theme.spXs
                                    Repeater {
                                        model: row.keys
                                        delegate: Rectangle {
                                            id: cap
                                            required property string modelData
                                            implicitWidth: Math.min(keyRow.width, capText.implicitWidth + 2 * Theme.spSm)
                                            implicitHeight: Math.max(Theme.chipHSmall, capText.implicitHeight + 2 * Theme.spXs)
                                            radius: Theme.radiusSm
                                            // Filled caps in bold, outlined in
                                            // quiet, bright mono (R3-111).
                                            color: Style.fills ? Theme.chipBg : "transparent"
                                            border.color: Theme.borderStrong
                                            border.width: 1
                                            Text {
                                                id: capText
                                                anchors.centerIn: parent
                                                width: Math.max(0, cap.width - 2 * Theme.spSm)
                                                horizontalAlignment: Text.AlignHCenter
                                                wrapMode: Text.Wrap
                                                textFormat: Text.PlainText
                                                text: cap.modelData
                                                color: Theme.text
                                                font.family: Theme.fontMono
                                                font.pixelSize: Theme.fsXs
                                                font.weight: Theme.fwTitle
                                            }
                                        }
                                    }
                                }
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 1
                                    color: Theme.border
                                }
                            }
                        }
                    }
                }
            }
            // A row cut by the footer read as the end of the sheet: a soft
            // edge says there is more below (EYES-8).
            ScrollFade {
                objectName: "key-sheet-fade"
                parent: flick
                anchors.fill: parent
                flick: flick
                color: Theme.modalFill
            }
        }

        // The footer is one dim line (a-33, N/X-Keys): "Изменить сочетание
        // — Настройки → Клавиши · Ctrl / тоже открывает этот экран". No
        // accent, no scroll hint (the fade says there is more; the keys
        // scroll it all the same).
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.sp2xl
            Layout.rightMargin: Theme.sp2xl
            Layout.bottomMargin: Theme.spXl
            spacing: Theme.spXs
            Text {
                objectName: "key-sheet-edit"
                textFormat: Text.PlainText
                text: I18n.t("keys.sheet.edit")
                color: editCA.hovered ? Theme.text : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: editCA.hovered || editCA.keyboardFocused
                topPadding: Theme.spSm
                bottomPadding: Theme.spSm
                ClickArea {
                    id: editCA
                    objectName: "hotkeys-edit"
                    label: parent.text
                    onActivated: {
                        root.close();
                        root.editRequested();
                    }
                }
            }
            Text {
                objectName: "key-sheet-footer"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                visible: root.width >= Theme.px(550) && !!I18n.shortcut("hotkeys.open")
                text: "· " + I18n.t("keys.sheet.footer").arg(I18n.shortcut("hotkeys.open"))
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                elide: Text.ElideRight
            }
        }
    }
}
