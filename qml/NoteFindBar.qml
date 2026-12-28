pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Find & Replace in the open note (Ctrl+F / Ctrl+H):
// - Return / ↓ / F3: next match; Shift+Return / ↑ / Shift+F3: previous match
// - Aa: Match case; Ab: Whole word; .*: Regular expression
// - ё→е folding in case-insensitive non-regex mode
// - Replace & Replace All (atomic single Undo)
// - "5000+" cap indicator and 100ms debounce on textChanged
// - Scrollbar tick marks in both normal and virtualRows modes
Rectangle {
    id: root
    objectName: "note-find-bar"

    required property TextEdit editor
    required property Flickable flickable
    // A block view draws virtualized rows. The hidden source has no useful
    // glyph rectangles, so let its owner reveal and select the hit.
    property bool virtualRows: false
    property bool readOnly: false
    signal revealMatch(int offset)
    signal returnToMatch(int offset, int size)
    signal replacedText(string newText)

    property bool caseSensitive: false
    property bool wholeWord: false
    property bool useRegex: false
    property bool replaceVisible: false
    property bool regexError: false
    property bool capped: false

    readonly property string query: field.text
    // Where each match starts and its length (variable for regex).
    property var matches: []
    property var matchLengths: []
    property int current: -1
    readonly property bool opened: root.visible
    readonly property bool hasKeys: field.activeFocus || replaceField.activeFocus

    signal closed()

    visible: false
    z: 20
    width: mainCol.implicitWidth + 2 * Theme.spSm
    height: mainCol.implicitHeight + 2 * Theme.spXs
    radius: Theme.popupRadius
    color: Theme.popupFill
    border.width: 1
    border.color: root.regexError ? Theme.danger : Theme.popupBorder
    ElevationShadow {
        offset: Theme.popupShadowOffset
        depth: Theme.popupShadowDepth
        radius: root.radius
        color: Theme.popupShadow
    }

    function _fold(s: string): string {
        return s.toLowerCase().replace(/\u0451/g, "\u0435");
    }
    function _escapeRegex(s: string): string {
        return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    }
    function _isWordChar(ch: string): bool {
        if (!ch || ch.length === 0) return false;
        return /[\p{L}\p{N}_]/u.test(ch);
    }
    function _curLen(): int {
        if (root.current < 0 || root.current >= root.matchLengths.length) return root.query.length;
        return root.matchLengths[root.current];
    }

    Timer {
        id: searchDebounce
        interval: 100
        repeat: false
        property int pendingFrom: -1
        onTriggered: root._search(pendingFrom)
    }

    // Open Find (or select query if already focused).
    function open() {
        root.replaceVisible = false;
        if (root.visible && field.activeFocus) {
            field.selectAll();
            return;
        }
        const picked = root.editor.selectedText;
        const from = Math.min(root.editor.selectionStart, root.editor.cursorPosition);
        if (picked.length > 0 && picked.indexOf(String.fromCharCode(0x2029)) < 0 && picked.indexOf("\n") < 0)
            field.text = picked;
        root.visible = true;
        field.forceActiveFocus();
        field.selectAll();
        searchDebounce.stop();
        root._search(from);
    }
    // Open Find & Replace (Ctrl+H).
    function openReplace() {
        const picked = root.editor.selectedText;
        const from = Math.min(root.editor.selectionStart, root.editor.cursorPosition);
        if (picked.length > 0 && picked.indexOf(String.fromCharCode(0x2029)) < 0 && picked.indexOf("\n") < 0)
            field.text = picked;
        root.replaceVisible = !root.readOnly;
        root.visible = true;
        if (field.text.length > 0 && !root.readOnly) {
            replaceField.forceActiveFocus();
            replaceField.selectAll();
        } else {
            field.forceActiveFocus();
            field.selectAll();
        }
        searchDebounce.stop();
        root._search(from);
    }
    function close() {
        if (!root.visible) return;
        searchDebounce.stop();
        const at = root.current >= 0 && root.current < root.matches.length ? root.matches[root.current] : -1;
        const sz = root._curLen();
        root.visible = false;
        if (root.virtualRows) root.returnToMatch(at, sz);
        else {
            root.editor.forceActiveFocus();
            if (at >= 0) root.editor.select(at, at + sz);
        }
        root.closed();
    }
    function dismiss() {
        searchDebounce.stop();
        root.visible = false;
        root.matches = [];
        root.matchLengths = [];
        root.current = -1;
        root.capped = false;
        root.regexError = false;
    }
    function step(delta: int) {
        if (root.matches.length === 0) return;
        root.current = (root.current + delta + root.matches.length) % root.matches.length;
        root._reveal();
    }

    function _replaceOne() {
        if (root.readOnly || root.matches.length === 0 || root.current < 0 || root.regexError) return;
        const pos = root.matches[root.current];
        const len = root._curLen();
        const text = root.editor.text;
        let rep = replaceField.text;
        if (root.useRegex) {
            try {
                const rx = new RegExp(field.text, root.caseSensitive ? "" : "i");
                rep = text.substring(pos, pos + len).replace(rx, rep);
            } catch (err) {
                root.regexError = true;
                return;
            }
        }
        const nextText = text.substring(0, pos) + rep + text.substring(pos + len);
        root._applyAtomicReplace(pos, pos + len, rep, nextText);
        root._search(pos + rep.length);
    }

    function _replaceAll() {
        if (root.readOnly || root.matches.length === 0 || root.regexError) return;
        const text = root.editor.text;
        const q = field.text;
        const rep = replaceField.text;
        let nextText = text;
        if (root.useRegex) {
            try {
                const pat = root.wholeWord ? "\\b(?:" + q + ")\\b" : q;
                const rx = new RegExp(pat, "g" + (root.caseSensitive ? "" : "i"));
                nextText = text.replace(rx, rep);
            } catch (err) {
                root.regexError = true;
                return;
            }
        } else {
            // Walk matches backwards so offsets stay exact.
            const parts = [];
            let cursor = 0;
            for (let i = 0; i < root.matches.length; i++) {
                const p = root.matches[i];
                const l = root.matchLengths[i];
                parts.push(text.substring(cursor, p));
                parts.push(rep);
                cursor = p + l;
            }
            parts.push(text.substring(cursor));
            nextText = parts.join("");
        }
        if (nextText === text) return;
        // Single atomic selection replacement = one Undo step!
        root._applyAtomicReplace(0, text.length, nextText, nextText);
        root._search(0);
    }

    function _applyAtomicReplace(selStart: int, selEnd: int, insertion: string, fullText: string) {
        void(fullText);
        root.editor.remove(selStart, selEnd);
        root.editor.insert(selStart, insertion);
        root.replacedText(root.editor.text);
    }

    function _search(from: int) {
        const q = field.text;
        const text = root.editor.text;
        const out = [];
        const lens = [];
        let isCap = false;
        root.regexError = false;
        const kCap = 5000;

        if (q.length > 0) {
            if (root.useRegex) {
                try {
                    const pat = root.wholeWord ? "\\b(?:" + q + ")\\b" : q;
                    const rx = new RegExp(pat, "g" + (root.caseSensitive ? "" : "i"));
                    let m;
                    while ((m = rx.exec(text)) !== null) {
                        if (m[0].length === 0) {
                            rx.lastIndex++;
                            continue;
                        }
                        if (out.length >= kCap) {
                            isCap = true;
                            break;
                        }
                        out.push(m.index);
                        lens.push(m[0].length);
                    }
                } catch (err) {
                    root.regexError = true;
                }
            } else {
                const hay = root.caseSensitive ? text : root._fold(text);
                const needle = root.caseSensitive ? q : root._fold(q);
                for (let at = hay.indexOf(needle); at >= 0; at = hay.indexOf(needle, at + Math.max(1, needle.length))) {
                    if (root.wholeWord) {
                        const before = at > 0 ? text.charAt(at - 1) : "";
                        const after = at + needle.length < text.length ? text.charAt(at + needle.length) : "";
                        if (root._isWordChar(before) || root._isWordChar(after)) continue;
                    }
                    if (out.length >= kCap) {
                        isCap = true;
                        break;
                    }
                    out.push(at);
                    lens.push(needle.length);
                }
            }
        }
        const before = root.current >= 0 && root.current < root.matches.length ? root.matches[root.current] : -1;
        const anchor = from >= 0 ? from : before >= 0 ? before : Math.min(root.editor.selectionStart, root.editor.cursorPosition);
        root.capped = isCap;
        root.matches = out;
        root.matchLengths = lens;
        let pick = out.length > 0 ? 0 : -1;
        for (let i = 0; i < out.length; i++) {
            if (out[i] >= anchor) { pick = i; break; }
        }
        root.current = pick;
        root._reveal();
    }

    function _reveal() {
        if (root.virtualRows) {
            root.revealMatch(root.current < 0 ? -1 : root.matches[root.current]);
            return;
        }
        if (root.current < 0) return;
        const r = root.editor.positionToRectangle(root.matches[root.current]);
        const top = root.editor.y + r.y;
        const f = root.flickable;
        if (top >= f.contentY + root.height + Theme.spMd && top + r.height <= f.contentY + f.height) return;
        const want = top - f.height / 3;
        f.contentY = Math.max(0, Math.min(want, Math.max(0, f.contentHeight - f.height)));
    }

    onCaseSensitiveChanged: if (root.visible) root._search(-1)
    onWholeWordChanged: if (root.visible) root._search(-1)
    onUseRegexChanged: if (root.visible) root._search(-1)
    Connections {
        target: root.editor
        enabled: root.visible
        function onTextChanged() {
            searchDebounce.pendingFrom = -1;
            searchDebounce.restart();
        }
    }

    Column {
        id: mainCol
        anchors.centerIn: parent
        spacing: Theme.spXs

        Row {
            id: row
            spacing: Theme.spSm

            // Expand/collapse Replace row button
            Rectangle {
                id: repToggle
                objectName: "note-find-replace-toggle"
                visible: !root.readOnly
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(20)
                height: Theme.px(20)
                radius: Theme.radiusSm
                color: root.replaceVisible ? Theme.accentSoft : repTogCA.hovered ? Theme.panel3 : "transparent"
                Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: root.replaceVisible ? "▾" : "▸"
                    color: root.replaceVisible ? Theme.accentStrong : Theme.textMuted
                    font.pixelSize: Theme.fsXs
                }
                ClickArea {
                    id: repTogCA
                    label: I18n.t("notes.find.replaceToggle")
                    onActivated: root.replaceVisible = !root.replaceVisible
                }
            }

            QQC.TextField {
                id: field
                objectName: "note-find-field"
                QQC.ContextMenu.menu: TextEditMenu { editor: field }
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(200)
                placeholderText: I18n.t("notes.find.placeholder")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                leftPadding: Theme.spSm
                background: Item { implicitHeight: Theme.px(26) }
                onTextChanged: {
                    if (!root.visible) return;
                    searchDebounce.pendingFrom = root.current >= 0 ? root.matches[root.current] : -1;
                    searchDebounce.restart();
                }
                Keys.onShortcutOverride: event => {
                    if (event.matches(StandardKey.Find)
                            || event.key === Qt.Key_F3
                            || (event.key === Qt.Key_H && (event.modifiers & Qt.ControlModifier))
                            || (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier))
                        event.accepted = true;
                }
                Keys.onPressed: (event) => {
                    const mods = event.modifiers & ~Qt.KeypadModifier;
                    if (event.matches(StandardKey.Find)) {
                        field.selectAll();
                        event.accepted = true;
                    } else if (event.key === Qt.Key_H && (mods & Qt.ControlModifier)) {
                        if (!root.readOnly) {
                            root.replaceVisible = true;
                            replaceField.forceActiveFocus();
                        }
                        event.accepted = true;
                    } else if (event.key === Qt.Key_F3) {
                        searchDebounce.stop();
                        root._search(root.current >= 0 ? root.matches[root.current] : -1);
                        root.step((mods & Qt.ShiftModifier) ? -1 : 1);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Escape && mods === Qt.NoModifier) {
                        root.close();
                        event.accepted = true;
                    } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (mods === Qt.NoModifier || mods === Qt.ShiftModifier)) {
                        if (searchDebounce.running) {
                            searchDebounce.stop();
                            root._search(root.current >= 0 ? root.matches[root.current] : -1);
                        }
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
                objectName: "note-find-count"
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.query.length === 0 ? ""
                    : root.regexError ? I18n.t("notes.find.regexInvalid")
                    : root.matches.length === 0 ? I18n.t("notes.find.none")
                    : I18n.t("notes.find.count").arg(root.current + 1).arg(root.capped ? I18n.t("notes.find.cap") : String(root.matches.length))
                color: root.query.length > 0 && (root.matches.length === 0 || root.regexError) ? Theme.danger : Theme.textMuted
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
            // Case sensitive (Aa)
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
            // Whole word (Ab)
            Rectangle {
                id: wordButton
                objectName: "note-find-whole-word"
                anchors.verticalCenter: parent.verticalCenter
                width: wordText.implicitWidth + 2 * Theme.spXs
                height: Theme.px(20)
                radius: Theme.radiusSm
                color: root.wholeWord ? Theme.accentSoft : wordCA.hovered ? Theme.panel3 : "transparent"
                border.width: root.wholeWord ? 1 : 0
                border.color: Theme.accent
                Text {
                    id: wordText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: I18n.t("notes.find.wholeWordGlyph")
                    color: root.wholeWord ? Theme.accentStrong : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                ClickArea {
                    id: wordCA
                    label: I18n.t("notes.find.wholeWord")
                    checkable: true
                    checked: root.wholeWord
                    onActivated: root.wholeWord = !root.wholeWord
                }
            }
            // Regex (.*)
            Rectangle {
                id: regexButton
                objectName: "note-find-regex"
                anchors.verticalCenter: parent.verticalCenter
                width: regexText.implicitWidth + 2 * Theme.spXs
                height: Theme.px(20)
                radius: Theme.radiusSm
                color: root.useRegex ? Theme.accentSoft : regexCA.hovered ? Theme.panel3 : "transparent"
                border.width: root.useRegex ? 1 : 0
                border.color: root.regexError ? Theme.danger : Theme.accent
                Text {
                    id: regexText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: I18n.t("notes.find.regexGlyph")
                    color: root.regexError ? Theme.danger : (root.useRegex ? Theme.accentStrong : Theme.textMuted)
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                }
                ClickArea {
                    id: regexCA
                    label: I18n.t("notes.find.regex")
                    checkable: true
                    checked: root.useRegex
                    onActivated: root.useRegex = !root.useRegex
                }
            }
            KeyHint {
                anchors.verticalCenter: parent.verticalCenter
                keys: "Esc"
                always: true
            }
        }

        // Replace row (Ctrl+H)
        Row {
            id: replaceRow
            objectName: "note-replace-row"
            visible: root.replaceVisible && !root.readOnly
            spacing: Theme.spSm
            Item { width: Theme.px(20); height: 1 }
            QQC.TextField {
                id: replaceField
                objectName: "note-replace-field"
                QQC.ContextMenu.menu: TextEditMenu { editor: replaceField }
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(200)
                placeholderText: I18n.t("notes.find.replacePlaceholder")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                leftPadding: Theme.spSm
                background: Item { implicitHeight: Theme.px(26) }
                Keys.onEscapePressed: root.close()
                Keys.onReturnPressed: root._replaceOne()
                Keys.onEnterPressed: root._replaceOne()
                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_F3) {
                        root.step((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                        event.accepted = true;
                    }
                }
            }
            PillButton {
                objectName: "note-replace-one"
                anchors.verticalCenter: parent.verticalCenter
                small: true
                enabled: root.matches.length > 0 && !root.regexError
                text: I18n.t("notes.find.replace")
                onClicked: root._replaceOne()
            }
            PillButton {
                objectName: "note-replace-all"
                anchors.verticalCenter: parent.verticalCenter
                small: true
                enabled: root.matches.length > 0 && !root.regexError
                text: I18n.t("notes.find.replaceAll")
                onClicked: root._replaceAll()
            }
        }
    }

    // ── The tints, under the text ───────────────────────────────────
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
            for (let i = 0; i < list.length; i++) all.push({ idx: i, pos: list[i], len: root.matchLengths[i] || root.query.length });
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
            out.push({ idx: i, pos: list[i], len: root.matchLengths[i] || root.query.length });
        }
        if (!hasCur && root.current >= 0 && root.current < list.length)
            out.push({ idx: root.current, pos: list[root.current], len: root.matchLengths[root.current] || root.query.length });
        return out;
    }
    readonly property var _scrollbarMarks: {
        if (!root.visible || root.matches.length === 0) return [];
        const list = root.matches;
        if (list.length <= 150) {
            const all = [];
            for (let i = 0; i < list.length; i++)
                all.push({ pos: list[i], cur: i === root.current, exact: !root.virtualRows });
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
            out.push({ pos: list[root.current], cur: true, exact: !root.virtualRows });
        return out;
    }
    function _rect(p: int): rect {
        return root.editor.positionToRectangle(Math.min(p, root.editor.length));
    }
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
                    model: root._layoutKey >= 0 ? root._spans(hit.modelData.pos, hit.modelData.pos + hit.modelData.len) : []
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
    // Scrollbar tick marks — enabled in both standard and virtualRows mode.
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
