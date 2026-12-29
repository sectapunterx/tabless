pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Find in the open note (dogfood 2026-10-30): Ctrl+F with the keyboard in
// the note's text opens this over the note's top right corner; the words
// selected there are the first query. Return / ↓ the next match, Shift+Return
// / ↑ the one before, "Аа" minds the case, Esc closes with the match
// selected in the text. Every match is tinted quietly, the current one
// strongly; the scrollbar beside the note has a mark for each.
//
// Put it in the editor's Flickable: the bar stays over the viewport, the
// tints go under the text into the flickable's content.
Rectangle {
    id: root
    objectName: "note-find-bar"

    required property TextEdit editor
    required property Flickable flickable
    // A block view draws virtualized rows. The hidden source has no useful
    // glyph rectangles, so let its owner reveal and select the hit.
    property bool virtualRows: false
    signal revealMatch(int offset)
    signal returnToMatch(int offset, int size)

    property bool caseSensitive: false
    readonly property string query: field.text
    // Where each match starts; all are query.length long.
    property var matches: []
    property int current: -1
    property int totalMatches: 0
    property int ordinal: -1
    // A paged log or a workbook owns the document. The bar still handles
    // selection, shortcuts, tinting and focus restoration for its current page.
    property bool externalSearch: false
    property string placeholder: I18n.t("notes.find.placeholder")
    property bool searching: false
    signal searchRequested(string query, bool sensitive, int anchor, int ordinal)
    function present(result) {
        root.searching = false;
        root.current = -1;
        root.matches = result.positions || [];
        root.totalMatches = result.total || 0;
        root.ordinal = result.ordinal ?? -1;
        root.current = result.current ?? -1;
        if (root.visible) root._reveal();
    }
    readonly property bool opened: root.visible
    // The query field has the keyboard: Ctrl+F there selects the query again.
    readonly property bool hasKeys: field.activeFocus

    signal closed()

    visible: false
    z: 20
    implicitWidth: row.implicitWidth + 2 * Theme.spSm
    implicitHeight: row.implicitHeight + 2 * Theme.spXs
    radius: Theme.popupRadius
    color: Theme.popupFill
    border.width: 1
    border.color: Theme.popupBorder
    ElevationShadow {
        offset: Theme.popupShadowOffset
        depth: Theme.popupShadowDepth
        radius: root.radius
        color: Theme.popupShadow
    }

    // Open, or take the keyboard back to an open bar: the selection in the
    // text (one line of it) is the query.
    function open() {
        if (root.visible && field.activeFocus) {
            field.selectAll();
            return;
        }
        const picked = root.editor.selectedText;
        // Read before the field takes the keyboard: the text's selection
        // goes when it loses it.
        const from = Math.min(root.editor.selectionStart, root.editor.cursorPosition);
        // One line: a text item's selection separates lines with U+2029.
        if (picked.length > 0 && picked.indexOf(String.fromCharCode(0x2029)) < 0 && picked.indexOf("\n") < 0) field.text = picked;
        root.visible = true;
        field.forceActiveFocus();
        field.selectAll();
        root._search(from);
    }
    // Closes and hands the keyboard to the text, the match selected there.
    function close() {
        if (!root.visible) return;
        const at = root.current >= 0 && root.current < root.matches.length ? root.matches[root.current] : -1;
        root.visible = false;
        searchDelay.stop();
        root.searching = false;
        if (root.virtualRows) root.returnToMatch(at, root.query.length);
        else {
            root.editor.forceActiveFocus();
            if (at >= 0) root.editor.select(at, at + root.query.length);
        }
        root.closed();
    }
    // Hides without touching the text (another note opened, the view changed).
    function dismiss() {
        root.visible = false;
        searchDelay.stop();
        root.present({});
    }
    function step(delta: int) {
        if (searchDelay.running) {
            searchDelay.stop();
            root._search(searchDelay.anchor, true);
            return;
        }
        if (root.totalMatches === 0 || root.searching) return;
        const ordinal = (root.ordinal + delta + root.totalMatches) % root.totalMatches;
        if (root.externalSearch) {
            root.searching = true;
            root.searchRequested(field.text, root.caseSensitive, -1, ordinal);
            return;
        }
        const local = root.current + ordinal - root.ordinal;
        if (local >= 0 && local < root.matches.length) {
            root.current = local;
            root.ordinal = ordinal;
            root._reveal();
        } else {
            root.present(AppController.findTextWindow(root.editor.text, field.text, root.caseSensitive, -1, ordinal));
        }
    }

    Timer {
        id: searchDelay
        property int anchor: 0
        interval: 120
        onTriggered: root._search(searchDelay.anchor, true)
    }

    // Preserve the match as the query is edited. Only visible markers cross
    // into JavaScript. Repeated words beyond any single window remain reachable.
    function _search(from, immediate) {
        searchDelay.stop();
        const q = field.text;
        if (!q.length) {
            root.present({});
            return;
        }
        const before = root.current >= 0 && root.current < root.matches.length ? root.matches[root.current] : -1;
        const anchor = from >= 0 ? from : before >= 0 ? before : Math.min(root.editor.selectionStart, root.editor.cursorPosition);
        if (!immediate && (root.externalSearch || root.editor.length > 512 * 1024)) {
            root.searching = true;
            searchDelay.anchor = anchor;
            searchDelay.restart();
        } else if (root.externalSearch) {
            root.searching = true;
            root.searchRequested(q, root.caseSensitive, anchor, -1);
        } else {
            root.present(AppController.findTextWindow(root.editor.text, q, root.caseSensitive, anchor, -1));
        }
    }
    // The current match into view, a third down the viewport when it has to move.
    function _reveal() {
        if (root.virtualRows) {
            root.revealMatch(root.current < 0 ? -1 : root.matches[root.current]);
            return;
        }
        if (root.current >= 0) root.revealPosition(root.matches[root.current], root.query.length);
    }
    function revealPosition(pos: int, length: int) {
        const f = root.flickable;
        if (!f) return;
        const r = root.editor.positionToRectangle(pos);
        // Keep both ends of a match visible in horizontally scrollable code.
        // Leave the reader's scroll position alone when the hit is in view.
        if (f.width > 0 && f.contentWidth > f.width) {
            const end = root.editor.positionToRectangle(Math.min(root.editor.length, pos + length));
            const x = root.editor.x + r.x;
            const other = end.y === r.y ? root.editor.x + end.x : x;
            const left = Math.min(x, other);
            const right = Math.max(x, other);
            const pad = Theme.spMd;
            if (left < f.contentX + pad || right > f.contentX + f.width - pad) {
                const wide = right - left > f.width - 2 * pad;
                const target = wide ? x - pad : (left + right - f.width) / 2;
                f.contentX = Math.max(f.originX, Math.min(target, f.originX + f.contentWidth - f.width));
            }
        }
        const top = root.editor.y + r.y;
        if (top >= f.contentY + root.height + Theme.spMd && top + r.height <= f.contentY + f.height) return;
        const want = top - f.height / 3;
        f.contentY = Math.max(0, Math.min(want, Math.max(0, f.contentHeight - f.height)));
    }

    onCaseSensitiveChanged: if (root.visible) root._search(-1)
    Connections {
        target: root.editor
        enabled: root.visible && !root.externalSearch
        function onTextChanged() { root._search(-1) }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.spSm

        QQC.TextField {
            id: field
            objectName: "note-find-field"
            QQC.ContextMenu.menu: TextEditMenu { editor: field }
            anchors.verticalCenter: parent.verticalCenter
            width: root.flickable && root.flickable.width > 0
                ? Math.max(Theme.px(64), Math.min(Theme.px(200), root.flickable.width - countText.implicitWidth - Theme.px(185)))
                : Theme.px(200)
            placeholderText: root.placeholder
            placeholderTextColor: Theme.textDim
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            leftPadding: Theme.spSm
            background: Item { implicitHeight: Theme.px(26) }
            onTextChanged: if (root.visible) root._search(root.current >= 0 ? root.matches[root.current] : -1)
            Keys.onShortcutOverride: event => {
                if (event.matches(StandardKey.Find) || event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious)
                        || (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier))
                    event.accepted = true;
            }
            Keys.onPressed: (event) => {
                const mods = event.modifiers & ~Qt.KeypadModifier;
                if (event.matches(StandardKey.Find)) {
                    field.selectAll();
                    event.accepted = true;
                } else if (event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious)) {
                    root.step(event.matches(StandardKey.FindPrevious) ? -1 : 1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Escape && mods === Qt.NoModifier) {
                    root.close();
                    event.accepted = true;
                } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (mods === Qt.NoModifier || mods === Qt.ShiftModifier)) {
                    root.step(mods === Qt.ShiftModifier ? -1 : 1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Down && mods === Qt.NoModifier) {
                    root.step(1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Up && mods === Qt.NoModifier) {
                    root.step(-1);
                    event.accepted = true;
                }
            }
        }
        Text {
            id: countText
            objectName: "note-find-count"
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.query.length === 0 ? ""
                : root.searching ? "…"
                : root.totalMatches === 0 ? I18n.t("notes.find.none")
                : I18n.t("notes.find.count").arg(root.ordinal + 1).arg(root.totalMatches)
            color: !root.searching && root.query.length > 0 && root.totalMatches === 0 ? Theme.danger : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Repeater {
            model: [{ glyph: "↑", delta: -1, label: "notes.find.prev" }, { glyph: "↓", delta: 1, label: "notes.find.next" }]
            delegate: Rectangle {
                id: stepButton
                required property var modelData
                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                width: Theme.px(22)
                height: Theme.px(20)
                radius: Theme.radiusSm
                color: stepCA.hovered ? Theme.panel3 : "transparent"
                border.width: 1
                border.color: Theme.border
                opacity: root.matches.length > 0 ? 1 : 0.5
                Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: stepButton.modelData.glyph
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                ClickArea {
                    id: stepCA
                    label: I18n.t(stepButton.modelData.label)
                    onActivated: root.step(stepButton.modelData.delta)
                }
            }
        }
        Rectangle {
            id: caseButton
            objectName: "note-find-case"
            anchors.verticalCenter: parent.verticalCenter
            width: caseText.implicitWidth + 2 * Theme.spXs
            height: Theme.px(20)
            radius: Theme.radiusSm
            color: root.caseSensitive ? Theme.accentSoft : caseCA.hovered ? Theme.panel3 : "transparent"
            border.width: root.caseSensitive ? 1 : 0
            border.color: Theme.accent
            Text {
                id: caseText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: I18n.t("notes.find.caseGlyph")
                color: root.caseSensitive ? Theme.accentStrong : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            ClickArea {
                id: caseCA
                label: I18n.t("notes.find.case")
                checkable: true
                checked: root.caseSensitive
                onActivated: root.caseSensitive = !root.caseSensitive
            }
        }
        KeyHint {
            anchors.verticalCenter: parent.verticalCenter
            keys: "Esc"
            always: true
        }
    }

    // ── The tints, under the text ───────────────────────────────────
    // positionToRectangle is not a binding source: the layout's own size and
    // the text stand in for "the lines moved".
    readonly property int _layoutKey: root.visible ? Math.round(root.editor.contentHeight) * 100000 + Math.round(root.editor.width) : 0
    readonly property real _viewTop: root.visible ? Math.max(0, Math.floor((root.flickable.contentY - root.editor.y - 400) / 200) * 200) : 0
    readonly property real _viewBottom: root.visible && root.flickable.height > 0
        ? Math.ceil((root.flickable.contentY + root.flickable.height - root.editor.y + 400) / 200) * 200
        : 0
    readonly property var _visibleMatches: {
        if (root.virtualRows || !root.visible || root.matches.length === 0) return [];
        const list = root.matches;
        if (list.length <= 150 || root._viewBottom <= 0) {
            const all = [];
            for (let i = 0; i < list.length; i++) all.push({ idx: i, pos: list[i] });
            return all;
        }
        const minPos = Math.max(0, root.editor.positionAt(0, root._viewTop) - root.query.length);
        const maxPos = Math.max(minPos, root.editor.positionAt(root.editor.width, root._viewBottom));
        let lo = 0, hi = list.length;
        while (lo < hi) {
            const mid = (lo + hi) >> 1;
            if (list[mid] < minPos) lo = mid + 1;
            else hi = mid;
        }
        const out = [];
        let hasCur = false;
        for (let i = lo; i < list.length && list[i] <= maxPos && out.length < 200; i++) {
            if (i === root.current) hasCur = true;
            out.push({ idx: i, pos: list[i] });
        }
        if (!hasCur && root.current >= 0 && root.current < list.length)
            out.push({ idx: root.current, pos: list[root.current] });
        return out;
    }
    readonly property var _scrollbarMarks: {
        if (root.virtualRows || !root.visible || root.matches.length === 0) return [];
        const list = root.matches;
        if (list.length <= 150) {
            const all = [];
            for (let i = 0; i < list.length; i++) all.push({ pos: list[i], cur: i === root.current, exact: true });
            return all;
        }
        const out = [];
        const step = Math.max(1, Math.ceil(list.length / 120));
        let hasCur = false;
        for (let i = 0; i < list.length; i += step) {
            if (i === root.current) hasCur = true;
            out.push({ pos: list[i], cur: i === root.current, exact: false });
        }
        if (!hasCur && root.current >= 0 && root.current < list.length)
            out.push({ pos: list[root.current], cur: true, exact: true });
        return out;
    }
    function _rect(p: int): rect {
        return root.editor.positionToRectangle(Math.min(p, root.editor.length));
    }
    // A match that wraps is one piece per line.
    function _spans(a: int, b: int): var {
        const out = [];
        let s = a;
        for (let guard = 0; s < b && guard < 16; guard++) {
            const rs = root._rect(s);
            const re = root._rect(b);
            if (Math.abs(re.y - rs.y) < 1) {
                out.push(Qt.rect(rs.x, rs.y, Math.max(0, re.x - rs.x), rs.height));
                break;
            }
            let lo = s, hi = b;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2);
                if (Math.abs(root._rect(mid).y - rs.y) < 1) lo = mid;
                else hi = mid - 1;
            }
            out.push(Qt.rect(rs.x, rs.y, Math.max(0, root._rect(lo).x - rs.x), rs.height));
            s = lo + 1;
        }
        return out;
    }
    Item {
        objectName: "note-find-tints"
        parent: root.editor.parent
        x: root.editor.x
        y: root.editor.y
        z: root.editor.z - 0.5
        visible: root.visible
        Repeater {
            model: root._visibleMatches
            delegate: Item {
                id: hit
                required property var modelData
                readonly property bool isCurrent: hit.modelData.idx === root.current
                Repeater {
                    model: root._layoutKey >= 0 ? root._spans(hit.modelData.pos, hit.modelData.pos + root.query.length) : []
                    delegate: Rectangle {
                        required property rect modelData
                        objectName: hit.isCurrent ? "note-find-current" : "note-find-match"
                        x: modelData.x - 1
                        y: modelData.y
                        width: modelData.width + 2
                        height: modelData.height
                        radius: Theme.radiusXs
                        color: hit.isCurrent ? Theme.withAlpha(Theme.warning, 0.55) : Theme.highlightBg
                        border.width: hit.isCurrent ? 1 : 0
                        border.color: Theme.warning
                    }
                }
            }
        }
    }
    // A mark per match on the right edge of the viewport, where the
    // scrollbar runs: where in the note they are.
    Item {
        objectName: "note-find-marks"
        parent: root.flickable
        anchors.right: parent ? parent.right : undefined
        anchors.top: parent ? parent.top : undefined
        anchors.bottom: parent ? parent.bottom : undefined
        width: Theme.spXs
        z: 19
        visible: root.visible && root.flickable.contentHeight > root.flickable.height
        Repeater {
            model: root._scrollbarMarks
            delegate: Rectangle {
                id: markBar
                required property var modelData
                width: parent ? parent.width : 0
                height: 2
                y: {
                    if (root._layoutKey < 0 || root.flickable.contentHeight <= 0) return 0;
                    const h = parent ? parent.height : 0;
                    if (markBar.modelData.exact)
                        return Math.round((root.editor.y + root._rect(markBar.modelData.pos).y) / root.flickable.contentHeight * h);
                    return Math.round(markBar.modelData.pos / Math.max(1, root.editor.length) * h);
                }
                color: markBar.modelData.cur ? Theme.warning : Theme.withAlpha(Theme.warning, 0.5)
            }
        }
    }
}
